#!/usr/bin/env python3
"""Provisiona el laboratorio de eventos y permisos de operación (P4/P5b).

Uso (solo sobre un proyecto propio, nuevo y aislado, preparado por el operador):
  python3 -B scripts/local/provision_operation_amqp.py \\
    --local-dir /ruta/preparada --project-name proyecto-propio \\
    --credentials-file /ruta/privada/operation.env [--dry-run]

El archivo explícito, regular y 0600 contiene exactamente:
  PROMETEO_OPERATION_PUBLISHER_USER=prometeo_operation_publisher
  PROMETEO_OPERATION_PUBLISHER_PASSWORD=<32 hex minúsculos>
  PROMETEO_OPERATION_CONSUMER_USER=prometeo_operation_events
  PROMETEO_OPERATION_CONSUMER_PASSWORD=<32 hex minúsculos distintos>
  PROMETEO_OPERATION_SERVICE_USER=prometeo_operation_service
  PROMETEO_OPERATION_SERVICE_PASSWORD=<32 hex minúsculos distintos>
  PROMETEO_OPERATION_REALTIME_USER=prometeo_operation_realtime
  PROMETEO_OPERATION_REALTIME_PASSWORD=<32 hex minúsculos distintos>
  PROMETEO_OPERATION_CATALOG_PUBLISHER_USER=prometeo_catalog_publisher
  PROMETEO_OPERATION_CATALOG_PUBLISHER_PASSWORD=<32 hex minúsculos distintos>
  PROMETEO_OPERATION_CATALOG_CONSUMER_USER=prometeo_operation_catalog
  PROMETEO_OPERATION_CATALOG_CONSUMER_PASSWORD=<32 hex minúsculos distintos>
  PROMETEO_OPERATION_REPORTS_CONSUMER_USER=prometeo_reports_consumer
  PROMETEO_OPERATION_REPORTS_CONSUMER_PASSWORD=<32 hex minúsculos distintos>

No genera, muestra ni reutiliza secretos de P1/P2b. Los secretos llegan por
stdin al contenedor usando el transporte de provision_rabbitmq.py. --dry-run
valida configuración/credenciales y muestra el plan offline, sin Docker ni
efectos. La importación aditiva de operation_definitions.json se repite de
forma idempotente; ante incompatibilidad del broker se detiene, nunca borra
colas ni recursos ajenos. No se toca P1, P2b ni guest.

Códigos: 0 correcto, 2 configuración/argumentos/credenciales, 4 broker.
"""
import argparse
import json
from pathlib import Path
import re
import stat
import sys

import provision_rabbitmq as transport

ROOT = Path(__file__).resolve().parents[2]
DEFINITIONS = ROOT / "infrastructure/rabbitmq/operation_definitions.json"
VHOST = "prometeo-operation-lab"
PUBLISHER = "prometeo_operation_publisher"
CONSUMER = "prometeo_operation_events"
SERVICE = "prometeo_operation_service"
REALTIME = "prometeo_operation_realtime"
CATALOG_PUBLISHER = "prometeo_catalog_publisher"
CATALOG_CONSUMER = "prometeo_operation_catalog"
REPORTS_CONSUMER = "prometeo_reports_consumer"
EXCHANGE = "prometeo.operation.events"
REQUEST_EXCHANGE = "prometeo.operation.permissions.request"
REPLY_EXCHANGE = "prometeo.operation.permissions.reply"
CATALOG_EXCHANGE = "prometeo.catalog.events"
CATALOG_QUEUE = "prometeo.operation.catalog.q"
QUEUE_PATTERN = r"^prometeo\.operation\.realtime\..*$"
PERMISSIONS = {
    PUBLISHER: ("^$", r"^prometeo\.operation\.events$", "^$"),
    CONSUMER: (QUEUE_PATTERN, QUEUE_PATTERN,
               r"^(prometeo\.operation\.events|prometeo\.operation\.realtime\..*)$"),
    SERVICE: ("^$", r"^prometeo\.operation\.permissions\.reply$",
              r"^prometeo\.operation\.permissions\.request\.q$"),
    REALTIME: (QUEUE_PATTERN,
               r"^(prometeo\.operation\.permissions\.request|prometeo\.operation\.realtime\..*)$",
               r"^(prometeo\.operation\.events|prometeo\.operation\.permissions\.reply\.q"
               r"|prometeo\.operation\.realtime\..*)$"),
    # Publicador de catálogo: escribe solo el exchange nuevo, no configura ni lee.
    CATALOG_PUBLISHER: ("^$", r"^prometeo\.catalog\.events$", "^$"),
    # Consumidor de operación: lee solo su cola de catálogo, sin escribir ni configurar.
    CATALOG_CONSUMER: ("^$", "^$", r"^prometeo\.operation\.catalog\.q$"),
    # Consumidor de reportes: solo lee su cola durable, sin escribir ni configurar.
    REPORTS_CONSUMER: ("^$", "^$", r"^prometeo\.reports\.operation\.q$"),
}
# Un archivo temporal privado dentro del contenedor evita asumir que
# rabbitmqctl import_definitions interpreta '-' como stdin.
IMPORT_SCRIPT = (
    'set -eu; umask 077; file=$(mktemp); '
    'trap \'rm -f "$file"\' EXIT; '
    'cat > "$file"; rabbitmqctl import_definitions "$file"'
)


def read_credentials(path):
    """Frontera de entrada estricta; los errores nunca contienen valores."""
    try:
        if path.is_symlink() or not path.is_file():
            raise ValueError("falta archivo regular de credenciales de operación")
        if stat.S_IMODE(path.stat().st_mode) != 0o600:
            raise ValueError("credenciales de operación requieren modo 0600")
        pairs = [line.split("=", 1) for line in path.read_text().splitlines() if line]
    except (OSError, UnicodeError) as error:
        raise ValueError("no se pudieron leer las credenciales de operación") from error
    if any(len(pair) != 2 for pair in pairs):
        raise ValueError("formato de credenciales de operación inválido")
    values = dict(pairs)
    keys = {f"PROMETEO_OPERATION_{role}_{field}"
            for role in ("PUBLISHER", "CONSUMER", "SERVICE", "REALTIME",
                 "CATALOG_PUBLISHER", "CATALOG_CONSUMER", "REPORTS_CONSUMER")
            for field in ("USER", "PASSWORD")}
    if len(values) != len(pairs) or set(values) != keys:
        raise ValueError("claves de credenciales de operación incompletas o inesperadas")
    accounts = {}
    for role, user in (("PUBLISHER", PUBLISHER), ("CONSUMER", CONSUMER),
                       ("SERVICE", SERVICE), ("REALTIME", REALTIME),
                       ("CATALOG_PUBLISHER", CATALOG_PUBLISHER),
                       ("CATALOG_CONSUMER", CATALOG_CONSUMER),
                       ("REPORTS_CONSUMER", REPORTS_CONSUMER)):
        if values[f"PROMETEO_OPERATION_{role}_USER"] != user:
            raise ValueError("usuario de operación inesperado")
        secret = values[f"PROMETEO_OPERATION_{role}_PASSWORD"]
        if not re.fullmatch(r"[0-9a-f]{32}", secret):
            raise ValueError("secreto de operación inválido")
        accounts[user] = secret
    if len(set(accounts.values())) != len(accounts):
        raise ValueError("los secretos de operación deben ser distintos")
    return accounts


class OperationBroker(transport.RabbitmqBroker):
    """Reutiliza transporte P1, no sus decisiones ni su plan de provisión."""

    def _text(self, payload, stdin=None, secret=None):
        # No emitir stdout/stderr del proceso: también podrían contener secretos
        # distintos del enviado o detalles internos del broker.
        result = self._raw(payload, stdin)
        if result.returncode:
            raise transport.BrokerError("operación fallida; comprobar disponibilidad del broker")
        return result.stdout

    def ping(self):
        self._text(["rabbitmq-diagnostics", "-q", "ping"])

    def authenticate(self, user, secret):
        result = self._raw(["sh", "-c", transport.SECRET_SCRIPT, "provision",
                            "authenticate_user", user], secret + "\n")
        if result.returncode == 0:
            return True
        if result.returncode != 70:
            raise transport.BrokerError("no se pudo comprobar la credencial")
        # Rabbitmqctl usa 70 para autenticación fallida; antes de sincronizar
        # descartar indisponibilidad del nodo, no diagnosticarla como password.
        self.ping()
        return False

    def import_topology(self, topology):
        self._text(["sh", "-c", IMPORT_SCRIPT, "operation-import"], json.dumps(topology))


def report(topology):
    print("Plan de eventos de operación (dry-run offline, sin efectos):")
    print(json.dumps(topology, indent=2))
    for user, permissions in PERMISSIONS.items():
        print(f"  usuario {user}, tags vacíos, ACL {permissions}")
    print("  secretos validados; se transmitirán únicamente por stdin")


def provision_users(broker, accounts):
    users = broker.users()
    permissions = broker.permissions(VHOST)
    for user, secret in accounts.items():
        if user not in users:
            broker.add_user(user, secret)
        elif not broker.authenticate(user, secret):
            broker.change_password(user, secret)
        if user in users and users[user].strip(" []"):
            broker.set_user_tags(user)
        if permissions.get(user) != PERMISSIONS[user]:
            broker.set_permissions(VHOST, user, *PERMISSIONS[user])


def run(args, runner):
    try:
        config = transport.settings(args)
    except OSError as error:
        raise ValueError("no se pudo leer la configuración Compose") from error
    accounts = read_credentials(args.credentials_file)
    try:
        topology = json.loads(DEFINITIONS.read_text())
    except (OSError, UnicodeError, json.JSONDecodeError) as error:
        raise ValueError("no se pudieron leer las definiciones de operación") from error
    if args.dry_run:
        report(topology)
        return 0
    broker = OperationBroker(config, runner)
    broker.ping()
    broker.import_topology(topology)
    provision_users(broker, accounts)
    print("Provisionado operación: topología importada, usuarios y ACL sincronizados")
    return 0


def arguments(argv=None):
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--local-dir", type=Path, default=ROOT / ".local")
    parser.add_argument("--compose-file", type=Path, default=ROOT / "docker-compose.yml")
    parser.add_argument("--project-name")
    parser.add_argument("--credentials-file", type=Path, required=True)
    parser.add_argument("--dry-run", action="store_true")
    return parser.parse_args(argv)


def main(argv=None, runner=None):
    args = arguments(argv)
    try:
        return run(args, runner or transport.run_command)
    except (ValueError, UnicodeError):
        print("Configuración inválida: revisar Compose, dev.env y credenciales de "
              "operación (archivo regular 0600 con las seis cuentas documentadas).",
              file=sys.stderr)
        return 2
    except (transport.BrokerError, OSError):
        print("Broker no disponible u operación fallida; detener y comprobar Docker/RabbitMQ, "
              "no interpretar como contraseña incorrecta.", file=sys.stderr)
        return 4


if __name__ == "__main__":
    sys.exit(main())
