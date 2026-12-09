"""Soporte compartido del arnés de aceptación P1 (broker RabbitMQ).

El mismo módulo lo importa el orquestador del host
(`scripts/local/run_rabbitmq_tests.py`), que lo usa para nombres, rutas y
saneado, y las pruebas que corren dentro del contenedor. Por eso `pika` se
importa de forma opcional: la suite unitaria debe pasar sin pika, sin Docker y
sin broker, y las pruebas de integración se omiten salvo opt-in explícito.

Nada de este módulo contiene secretos: las contraseñas solo se leen del archivo
0600 generado por `scripts/local/prepare_dev.py` y nunca se incluyen en
excepciones, `repr`, manifiestos ni logs.
"""
from __future__ import annotations

from dataclasses import dataclass, field
import json
import os
from pathlib import Path
import re
import secrets
import socket
import ssl
import stat
import tempfile
import time

try:  # pragma: no cover - depende del contenedor de integración
    import pika
except ImportError:  # la suite unitaria local no instala pika
    pika = None


VHOST = "prometeo-p1-lab"
HOST = "rabbitmq"
PORT = 5671
CLIENT_USER = "prometeo_p1_client"
WORKER_USER = "prometeo_p1_worker"
ACCOUNTS = (CLIENT_USER, WORKER_USER)

TOPIC_EXCHANGE = "prometeo.p1.lab.topic"
REQUEST_EXCHANGE = "prometeo.p1.lab.rpc.request"
REPLY_EXCHANGE = "prometeo.p1.lab.rpc.reply"
SMOKE_QUEUE = "prometeo.p1.lab.smoke"
REQUEST_QUEUE = "prometeo.p1.lab.rpc.request.q"
REPLY_QUEUE = "prometeo.p1.lab.rpc.reply.q"
SMOKE_ROUTING_KEY = "p1.smoke"
REQUEST_ROUTING_KEY = "p1.rpc.request"
REPLY_ROUTING_KEY = "p1.rpc.reply"

EXPECTED_EXCHANGES = {
    TOPIC_EXCHANGE: ("topic", True),
    REQUEST_EXCHANGE: ("direct", True),
    REPLY_EXCHANGE: ("direct", True),
}
EXPECTED_QUEUES = {
    SMOKE_QUEUE: ("classic", True),
    REQUEST_QUEUE: ("classic", True),
    REPLY_QUEUE: ("classic", True),
}
EXPECTED_BINDINGS = {
    (TOPIC_EXCHANGE, SMOKE_QUEUE, "queue", SMOKE_ROUTING_KEY),
    (REQUEST_EXCHANGE, REQUEST_QUEUE, "queue", REQUEST_ROUTING_KEY),
    (REPLY_EXCHANGE, REPLY_QUEUE, "queue", REPLY_ROUTING_KEY),
}
EXPECTED_PERMISSIONS = {
    CLIENT_USER: (
        "^$",
        r"^(prometeo\.p1\.lab\.topic|prometeo\.p1\.lab\.rpc\.request)$",
        r"^prometeo\.p1\.lab\.rpc\.reply\.q$",
    ),
    WORKER_USER: (
        "^$",
        r"^prometeo\.p1\.lab\.rpc\.reply$",
        r"^(prometeo\.p1\.lab\.smoke|prometeo\.p1\.lab\.rpc\.request\.q)$",
    ),
}

PROJECT_PREFIX = "prometeo-p1-"
RESOURCE_PREFIX = "p1-rabbitmq-"
RESOURCE_BASE = Path("/tmp/opencode")
FORBIDDEN_DIRECTORIES = ("catalog-flutter-e2e-6ms5fffj", ".local")
RUN_ID_PATTERN = re.compile(r"^[a-z0-9][a-z0-9-]{3,31}$")
SECRET_PATTERN = re.compile(r"(?<![0-9a-f])[0-9a-f]{32}(?![0-9a-f])")
REDACTED = "<oculto>"
SENSITIVE_KEY_MARKERS = ("PASSWORD", "SECRET", "TOKEN", "PRIVATE_KEY", "PRIVATE")

IT_VARIABLE = "PROMETEO_RABBITMQ_IT"
SNAPSHOT_SECTIONS = ("vhosts", "users", "permissions", "exchanges", "queues", "bindings")


class HarnessError(Exception):
    """Error del arnés sin datos sensibles."""


class SettingsError(HarnessError):
    """Configuración ausente o insegura; el mensaje nunca incluye secretos."""


# --- Nombres, rutas y aislamiento -------------------------------------------


def validate_run_id(run_id):
    if not isinstance(run_id, str) or not RUN_ID_PATTERN.fullmatch(run_id):
        raise SettingsError("run_id inválido: use 4-32 caracteres [a-z0-9-]")
    return run_id


def temporary_directory():
    """Directorio temporal privado en el host o dentro del contenedor."""
    base = "/tmp/opencode" if Path("/tmp/opencode").is_dir() else None
    return tempfile.TemporaryDirectory(dir=base)


def new_run_id(seed=None):
    """Identificador corto y único por corrida; permite inyectar uno en pruebas."""
    run_id = secrets.token_hex(5) if seed is None else seed
    return validate_run_id(run_id)


def project_name(run_id):
    """Proyecto Compose propio de la corrida, siempre con prefijo aprobado."""
    return PROJECT_PREFIX + validate_run_id(run_id)


def resource_directory(run_id, base=RESOURCE_BASE):
    """Directorio PROMETEO_LOCAL_DIR propio, bajo la base temporal aprobada."""
    return Path(base) / (RESOURCE_PREFIX + validate_run_id(run_id))


def validate_resource_directory(directory, run_id, base=RESOURCE_BASE):
    """Falla cerrado si el directorio no es exactamente el de esta corrida.

    Evita que una ruta mal calculada apunte a `.local/`, al material de otro
    arnés o a cualquier recurso compartido.
    """
    expected = resource_directory(run_id, base)
    path = Path(directory)
    if path.name in FORBIDDEN_DIRECTORIES or ".local" in path.parts:
        raise SettingsError("directorio de recursos prohibido")
    if path.is_symlink() or path.absolute() != expected.absolute():
        raise SettingsError(f"directorio de recursos fuera del aislado: {expected}")
    return path


# --- Archivos de entorno y credenciales -------------------------------------


def parse_dotenv_line(line):
    """Convierte una línea KEY=VALUE; devuelve None para vacías y comentarios."""
    text = line.strip()
    if not text or text.startswith("#"):
        return None
    key, separator, value = text.partition("=")
    key, value = key.strip(), value.strip()
    if not separator or not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", key):
        raise SettingsError("línea inválida en archivo de entorno")
    if len(value) >= 2 and value[0] == value[-1] == "'":
        value = value[1:-1].replace("\\'", "'").replace("\\\\", "\\")
    return key, value


def read_env_file(path):
    """Lee un dotenv sin interpretar secretos ni exportarlos."""
    values = {}
    for line in Path(path).read_text().splitlines():
        pair = parse_dotenv_line(line)
        if pair is not None:
            values[pair[0]] = pair[1]
    return values


CREDENTIAL_KEYS = {
    "PROMETEO_RABBITMQ_CLIENT_USER": (CLIENT_USER, False),
    "PROMETEO_RABBITMQ_CLIENT_PASSWORD": (CLIENT_USER, True),
    "PROMETEO_RABBITMQ_WORKER_USER": (WORKER_USER, False),
    "PROMETEO_RABBITMQ_WORKER_PASSWORD": (WORKER_USER, True),
}


@dataclass(frozen=True)
class Credentials:
    user: str
    password: str = field(repr=False)


def credentials_from_values(values):
    """Valida el contenido exacto de credentials.env; no expone secretos."""
    if set(values) != set(CREDENTIAL_KEYS):
        raise SettingsError("claves inesperadas en credenciales del broker")
    for key, (user, is_secret) in CREDENTIAL_KEYS.items():
        value = values[key]
        if is_secret:
            if not re.fullmatch(r"[0-9a-f]{32}", value):
                raise SettingsError(f"secreto inválido para {user}")
        elif value != user:
            raise SettingsError(f"usuario inesperado en {key}")
    secrets_found = [values[key] for key, (_, is_secret) in CREDENTIAL_KEYS.items()
                     if is_secret]
    if len(set(secrets_found)) != len(ACCOUNTS):
        raise SettingsError("secretos repetidos entre usuarios del broker")
    return {
        "client": Credentials(CLIENT_USER, values["PROMETEO_RABBITMQ_CLIENT_PASSWORD"]),
        "worker": Credentials(WORKER_USER, values["PROMETEO_RABBITMQ_WORKER_PASSWORD"]),
    }


def load_credentials(path):
    """Lee credenciales 0600 o falla cerrado; nunca incluye valores en el error."""
    path = Path(path)
    if path.is_symlink() or not path.is_file():
        raise SettingsError("faltan credenciales del broker")
    if stat.S_IMODE(path.stat().st_mode) != 0o600:
        raise SettingsError("permisos de credenciales distintos de 0600")
    pairs = [parse_dotenv_line(line) for line in path.read_text().splitlines()]
    values = dict(pair for pair in pairs if pair is not None)
    return credentials_from_values(values)


def credential_secrets(path):
    """Valores secretos solo para redactar salidas; no se serializan."""
    return tuple(item.password for item in load_credentials(path).values())


# --- Saneado de manifiestos y logs ------------------------------------------


def _sensitive_key(key):
    upper = str(key).upper()
    return any(marker in upper for marker in SENSITIVE_KEY_MARKERS)


def redact_text(text, secrets=()):
    """Sustituye secretos conocidos y tokens hex de 32 caracteres."""
    result = str(text)
    for secret in secrets:
        if secret:
            result = result.replace(secret, REDACTED)
    return SECRET_PATTERN.sub(REDACTED, result)


def sanitize_manifest(value, secrets=()):
    """Copia profunda con claves sensibles y secretos sustituidos."""
    if isinstance(value, dict):
        return {
            str(key): REDACTED if _sensitive_key(key)
            else sanitize_manifest(item, secrets)
            for key, item in value.items()
        }
    if isinstance(value, (list, tuple)):
        return [sanitize_manifest(item, secrets) for item in value]
    if isinstance(value, str):
        return redact_text(value, secrets)
    return value


# --- Instantáneas de topología ----------------------------------------------


def _json_rows(text, section):
    try:
        rows = json.loads(text or "[]")
    except json.JSONDecodeError as error:
        raise SettingsError(f"salida JSON inválida de {section}") from error
    if not isinstance(rows, list):
        raise SettingsError(f"salida inesperada de {section}")
    return rows


def _sorted_arguments(value):
    pairs = [[str(item[0]), str(item[1]), str(item[2])]
             for item in (value or []) if isinstance(item, list) and len(item) == 3]
    return sorted(pairs, key=lambda item: item[0])


def build_snapshot(raw):
    """Normaliza la salida JSON de `rabbitmqctl` para comparar antes/después."""
    vhosts = sorted(str(row["name"]) for row in _json_rows(raw["vhosts"], "vhosts"))
    users = sorted(
        ({"user": str(row["user"]), "tags": sorted(row.get("tags") or [])}
         for row in _json_rows(raw["users"], "users")),
        key=lambda row: row["user"])
    permissions = sorted(
        ({"user": str(row["user"]), "configure": str(row["configure"]),
          "write": str(row["write"]), "read": str(row["read"])}
         for row in _json_rows(raw["permissions"], "permissions")),
        key=lambda row: row["user"])
    exchanges = sorted(
        ({"name": str(row["name"]), "type": str(row["type"]),
          "durable": bool(row["durable"]), "auto_delete": bool(row["auto_delete"]),
          "internal": bool(row["internal"])}
         for row in _json_rows(raw["exchanges"], "exchanges")),
        key=lambda row: row["name"])
    queues = sorted(
        ({"name": str(row["name"]), "type": str(row["type"]),
          "durable": bool(row["durable"]), "auto_delete": bool(row["auto_delete"]),
          "arguments": _sorted_arguments(row.get("arguments"))}
         for row in _json_rows(raw["queues"], "queues")),
        key=lambda row: row["name"])
    bindings = sorted(
        ({"source": str(row["source_name"]),
          "destination": str(row["destination_name"]),
          "destination_kind": str(row["destination_kind"]),
          "routing_key": str(row["routing_key"]),
          "arguments": _sorted_arguments(row.get("arguments"))}
         for row in _json_rows(raw["bindings"], "bindings")),
        key=lambda row: (row["source"], row["destination"], row["routing_key"]))
    return {
        "vhosts": vhosts,
        "users": users,
        "permissions": permissions,
        "exchanges": exchanges,
        "queues": queues,
        "bindings": bindings,
    }


def topology_differences(before, after):
    """Secciones que cambiaron entre dos instantáneas normalizadas."""
    return {section: {"before": before.get(section), "after": after.get(section)}
            for section in SNAPSHOT_SECTIONS
            if before.get(section) != after.get(section)}


def topology_gaps(snapshot):
    """Lista legible de elementos aprobados que faltan o difieren."""
    gaps = []
    if snapshot.get("vhosts") != [VHOST]:
        gaps.append(f"vhosts inesperados: {snapshot.get('vhosts')}")
    exchanges = {row["name"]: row for row in snapshot.get("exchanges", [])}
    for name, (kind, durable) in EXPECTED_EXCHANGES.items():
        row = exchanges.get(name)
        if row is None or row["type"] != kind or row["durable"] != durable:
            gaps.append(f"exchange ausente o distinto: {name}")
    queues = {row["name"]: row for row in snapshot.get("queues", [])}
    for name, (kind, durable) in EXPECTED_QUEUES.items():
        row = queues.get(name)
        if row is None or row["type"] != kind or row["durable"] != durable:
            gaps.append(f"cola ausente o distinta: {name}")
    bindings = {
        (row["source"], row["destination"], row["destination_kind"], row["routing_key"])
        for row in snapshot.get("bindings", [])
    }
    for binding in EXPECTED_BINDINGS - bindings:
        gaps.append(f"binding ausente: {binding}")
    users = {row["user"]: row for row in snapshot.get("users", [])}
    for user in ACCOUNTS:
        if user not in users or users[user]["tags"]:
            gaps.append(f"usuario ausente o con tags: {user}")
    for row in snapshot.get("users", []):
        if row["user"] not in ACCOUNTS:
            gaps.append(f"usuario no aprobado: {row['user']}")
    permissions = {row["user"]: (row["configure"], row["write"], row["read"])
                   for row in snapshot.get("permissions", [])}
    for user, expected in EXPECTED_PERMISSIONS.items():
        if permissions.get(user) != expected:
            gaps.append(f"ACL ausente o distinta: {user}")
    return gaps


# --- Marcador persistente ---------------------------------------------------


def marker_body(run_id):
    return json.dumps({"kind": "p1-persistent-marker", "run_id": validate_run_id(run_id)},
                      sort_keys=True)


def parse_marker(body):
    try:
        text = body.decode("utf-8") if isinstance(body, bytes) else str(body)
        data = json.loads(text)
    except (UnicodeDecodeError, json.JSONDecodeError):
        return None
    if not isinstance(data, dict) or data.get("kind") != "p1-persistent-marker":
        return None
    if not isinstance(data.get("run_id"), str):
        return None
    return data


# --- Configuración e integración AMQP ---------------------------------------


@dataclass(frozen=True)
class IntegrationSettings:
    run_id: str
    host: str
    port: int
    virtual_host: str
    ca_file: Path
    credentials_file: Path
    marker: str
    state_dir: Path
    snapshot_before: Path
    snapshot_after: Path


def it_enabled(environ=None):
    return (os.environ if environ is None else environ).get(IT_VARIABLE) == "1"


def pika_available():
    return pika is not None


def integration_settings(environ=None):
    env = dict(os.environ if environ is None else environ)
    run_id = env.get("PROMETEO_P1_RUN_ID", "")
    if not run_id:
        raise SettingsError("falta PROMETEO_P1_RUN_ID para la integración")
    validate_run_id(run_id)
    try:
        port = int(env.get("PROMETEO_P1_PORT", str(PORT)))
    except ValueError as error:
        raise SettingsError("PROMETEO_P1_PORT no es numérico") from error
    marker = env.get("PROMETEO_P1_MARKER") or marker_body(run_id)
    state_dir = Path(env.get("PROMETEO_P1_STATE_DIR", "/state"))
    return IntegrationSettings(
        run_id=run_id,
        host=env.get("PROMETEO_P1_HOST", HOST),
        port=port,
        virtual_host=env.get("PROMETEO_P1_VHOST", VHOST),
        ca_file=Path(env.get("PROMETEO_P1_CA_FILE", "/tls/ca.crt")),
        credentials_file=Path(env.get("PROMETEO_P1_CREDENTIALS_FILE",
                                     "/creds/credentials.env")),
        marker=marker,
        state_dir=state_dir,
        snapshot_before=Path(env.get("PROMETEO_P1_SNAPSHOT_BEFORE",
                                     state_dir / "topology-before.json")),
        snapshot_after=Path(env.get("PROMETEO_P1_SNAPSHOT_AFTER",
                                    state_dir / "topology-after.json")),
    )


def ssl_context(cafile, minimum=None, maximum=None):
    context = ssl.create_default_context(cafile=str(cafile))
    context.check_hostname = True
    context.verify_mode = ssl.CERT_REQUIRED
    if minimum is not None:
        context.minimum_version = minimum
    if maximum is not None:
        context.maximum_version = maximum
    return context


def connection_parameters(settings, kind=None, *, user=None, password=None,
                          virtual_host=None, server_hostname=None, cafile=None):
    """Parámetros AMQP/TLS; una contraseña explícita solo se usa en negativos."""
    if pika is None:
        raise SettingsError("pika no está instalado en este intérprete")
    if kind is not None:
        credentials = load_credentials(settings.credentials_file)[kind]
        user = credentials.user
        password = credentials.password if password is None else password
    elif user is None or password is None:
        raise SettingsError("credenciales incompletas para la conexión")
    return pika.ConnectionParameters(
        host=settings.host,
        port=settings.port,
        virtual_host=settings.virtual_host if virtual_host is None else virtual_host,
        credentials=pika.PlainCredentials(user, password),
        ssl_options=pika.SSLOptions(
            ssl_context(cafile or settings.ca_file),
            server_hostname=settings.host if server_hostname is None else server_hostname),
        heartbeat=15,
        blocked_connection_timeout=10,
        socket_timeout=10,
        connection_attempts=1,
        retry_delay=0,
    )


def connect(settings, kind=None, **options):
    return pika.BlockingConnection(connection_parameters(settings, kind, **options))


def connection_failure_types():
    """Errores aceptados como rechazo de conexión TLS/AMQP."""
    if pika is None:
        return (OSError,)
    return (pika.exceptions.AMQPConnectionError, pika.exceptions.AMQPError,
            ssl.SSLError, OSError)


ACCESS_REFUSED_CODE = 403
ACCESS_REFUSED_TEXT = "ACCESS_REFUSED"


def denial_errors():
    """Único cierre aceptado como denegación ACL: canal cerrado por el broker.

    Un cierre iniciado por el cliente, un `ChannelWrongStateError` local o un
    cierre de conexión no cuentan como denegación y deben hacer fallar la
    prueba.
    """
    if pika is None:
        return (OSError,)
    return (pika.exceptions.ChannelClosedByBroker,)


@dataclass(frozen=True)
class CloseVerdict:
    origin: str
    reply_code: object
    reply_text: str
    access_refused: bool

    def describe(self):
        return (f"origin={self.origin} reply_code={self.reply_code!r} "
                f"reply_text={self.reply_text!r}")


def classify_close(origin, reply_code, reply_text):
    """Oráculo puro: solo un cierre de canal del broker con 403/ACCESS_REFUSED.

    `origin` distingue `broker`, `broker-connection`, `client`, `local` o
    `unavailable`; el texto debe contener literalmente `ACCESS_REFUSED`.
    """
    text = str(reply_text or "")
    accepted = (str(origin) == "broker"
                and reply_code == ACCESS_REFUSED_CODE
                and ACCESS_REFUSED_TEXT in text.upper())
    return CloseVerdict(str(origin), reply_code, text, accepted)


def close_origin(error):
    """Clasifica el origen del cierre a partir del tipo real de pika."""
    if pika is None:
        return "unavailable"
    if isinstance(error, pika.exceptions.ChannelClosedByBroker):
        return "broker"
    if isinstance(error, pika.exceptions.ConnectionClosedByBroker):
        return "broker-connection"
    if isinstance(error, (pika.exceptions.ChannelClosed,
                          pika.exceptions.ConnectionClosed,
                          pika.exceptions.ChannelWrongStateError)):
        return "client"
    return "local"


def close_verdict(error):
    return classify_close(close_origin(error),
                          getattr(error, "reply_code", None),
                          getattr(error, "reply_text", "") or "")


def assert_access_refused(error):
    """Falla si el cierre no es una denegación ACL iniciada por el broker."""
    verdict = close_verdict(error)
    if not verdict.access_refused:
        raise AssertionError(f"no es una denegación ACL del broker: {verdict.describe()}")
    return verdict


def raw_tls_handshake(settings, minimum, maximum, server_hostname=None, cafile=None):
    """Handshake TLS mínimo sin AMQP; devuelve la versión negociada."""
    context = ssl_context(cafile or settings.ca_file, minimum, maximum)
    with socket.create_connection((settings.host, settings.port), timeout=5) as raw:
        with context.wrap_socket(
                raw, server_hostname=settings.host if server_hostname is None
                else server_hostname) as tls:
            return tls.version()


def wait_for_message(connection, queue, timeout=15.0):
    """Primer mensaje disponible en la cola, con auto_ack; (None, None, None) si no hay."""
    channel = connection.channel()
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        method, properties, body = channel.basic_get(queue, auto_ack=True)
        if method is not None:
            return method, properties, body
        time.sleep(0.2)
    return None, None, None


def drain(connection, timeout=5.0):
    """Fuerza E/S hasta que el broker cierre; propaga la excepción de pika.

    `basic_publish` es asíncrono: devuelve antes de que el broker evalúe la ACL.
    La denegación de escritura solo se observa al procesar eventos.
    """
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        connection.process_data_events(time_limit=0.5)


@dataclass(frozen=True)
class DenialProbe:
    returned_while_open: bool
    error: object = None


def probe_publish_denial(connection, exchange, routing_key, body=b"denied",
                         timeout=5.0, drain_events=True):
    """Publica y, opcionalmente, fuerza E/S para capturar el cierre del broker.

    Devuelve `returned_while_open=True` cuando la llamada a `basic_publish`
    retornó con el canal abierto, que es el comportamiento normal: la
    denegación llega con el cierre del canal al procesar eventos. Con
    `drain_events=False` no se fuerza E/S y el resultado **no** debe
    interpretarse como denegación: es justo el falso positivo que el oráculo
    rechaza.
    """
    channel = connection.channel()
    channel.basic_publish(exchange, routing_key, body)
    returned_while_open = not channel.is_closed
    error = None
    if drain_events:
        try:
            drain(connection, timeout)
        except Exception as caught:  # noqa: BLE001 - el oráculo clasifica el tipo real
            error = caught
        if error is None:
            raise AssertionError("el broker no cerró el canal tras la publicación")
    return DenialProbe(returned_while_open, error)


def read_snapshot(path):
    return json.loads(Path(path).read_text())
