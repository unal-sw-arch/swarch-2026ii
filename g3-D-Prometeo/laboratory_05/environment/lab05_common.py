"""Utilidades compartidas por los scripts de entorno del Lab 5 (rol P3).

Solo usan la biblioteca estándar, OpenSSL (a través de ``dpop_client``) y la
CLI de Docker. No imprimen secretos de ``dev.env``.

Los scripts se pueden ejecutar desde otra copia del repositorio (por ejemplo,
un ``git worktree`` de la rama del laboratorio) mientras el stack medido está
en el commit de la línea base: ``--stack-dir`` apunta a la copia que levantó
el stack y de la que se leen ``.local/dev.env`` y ``.local/ca/ca.crt``.
"""
from __future__ import annotations

import base64
import http.client
import json
import os
from pathlib import Path
import socket
import ssl
import subprocess
import sys
from urllib.parse import urlsplit

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts" / "tests"))
from dpop_client import Installation  # noqa: E402,F401  (reexportado)

PRIVATE_DIR_NAME = "lab05"
COMPOSE_PROJECT_LABEL = "com.docker.compose.project"
COMPOSE_SERVICE_LABEL = "com.docker.compose.service"


class Lab05Error(RuntimeError):
    """Fallo esperado con un mensaje para el operador (sin traza)."""


# --------------------------------------------------------------------------
# Configuración del stack
# --------------------------------------------------------------------------

def parse_env_file(path: Path) -> dict[str, str]:
    """Lee un archivo KEY=VALUE como el ``dev.env`` de ``prepare_dev.py``."""
    values: dict[str, str] = {}
    for raw in Path(path).read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        value = value.strip()
        if len(value) >= 2 and value[0] == value[-1] and value[0] in "'\"":
            value = value[1:-1]
        values[key.strip()] = value
    return values


class Stack:
    """Datos públicos del stack preparado: proyecto Compose, orígenes y CA."""

    def __init__(self, stack_dir: Path, local_dir: Path | None = None):
        self.stack_dir = Path(stack_dir).resolve()
        self.local_dir = Path(local_dir).resolve() if local_dir else self.stack_dir / ".local"
        env_file = self.local_dir / "dev.env"
        if not env_file.is_file():
            raise Lab05Error(
                f"no existe {env_file}. Prepare el stack con scripts/local/start_stack.sh "
                "o indique --stack-dir / --local-dir")
        env = parse_env_file(env_file)
        self.project = env.get("COMPOSE_PROJECT_NAME", "")
        self.api_origin = env.get("PUBLIC_API_ORIGIN", "").rstrip("/")
        self.realtime_origin = env.get("REALTIME_PUBLIC_ORIGIN", "").rstrip("/")
        self.fixtures = env.get("PROMETEO_ENABLE_DEVELOPMENT_FIXTURES", "0") == "1"
        if not self.project or not self.api_origin:
            raise Lab05Error(f"{env_file} no tiene COMPOSE_PROJECT_NAME o PUBLIC_API_ORIGIN")
        self.ca_file = self.local_dir / "ca" / "ca.crt"
        if not self.ca_file.is_file():
            raise Lab05Error(f"falta la CA de desarrollo {self.ca_file}")

    @property
    def private_dir(self) -> Path:
        """Directorio privado (ignorado por Git) para CSV, respaldos y estado."""
        return self.local_dir / PRIVATE_DIR_NAME


def add_stack_arguments(parser):
    parser.add_argument("--stack-dir", type=Path, default=ROOT,
                        help="Copia del repositorio que levantó el stack (por defecto, esta)")
    parser.add_argument("--local-dir", type=Path, default=None,
                        help="Directorio privado preparado (por defecto, <stack-dir>/.local)")


def ensure_private_dir(path: Path) -> Path:
    """Crea ``path`` con modo 0700, también los directorios hasta ``lab05/``."""
    path.mkdir(mode=0o700, parents=True, exist_ok=True)
    chain = [path, *path.parents]
    names = [item.name for item in chain]
    limit = names.index(PRIVATE_DIR_NAME) + 1 if PRIVATE_DIR_NAME in names else 1
    for directory in chain[:limit]:
        directory.chmod(0o700)
    return path


def write_private_text(path: Path, text: str) -> None:
    """Escribe un archivo 0600 de forma atómica."""
    ensure_private_dir(path.parent)
    temporary = path.with_name(path.name + ".tmp")
    descriptor = os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(descriptor, "w", encoding="utf-8", newline="") as handle:
        handle.write(text)
    os.replace(temporary, path)
    path.chmod(0o600)


# --------------------------------------------------------------------------
# Docker
# --------------------------------------------------------------------------

def run(command, *, input_bytes=None, stdout=subprocess.PIPE, check=True, timeout=None):
    """Ejecuta un comando sin shell. Devuelve CompletedProcess con bytes."""
    try:
        result = subprocess.run(list(map(str, command)), input=input_bytes, stdout=stdout,
                                stderr=subprocess.PIPE, timeout=timeout, check=False)
    except FileNotFoundError as error:
        raise Lab05Error(f"no se encontró el ejecutable {command[0]!r}") from error
    if check and result.returncode != 0:
        detail = result.stderr.decode("utf-8", "replace").strip()
        raise Lab05Error(f"falló {' '.join(map(str, command[:3]))} …: {detail[-800:]}")
    return result


def compose_containers(project: str, service: str | None = None, *, all_states=False):
    """Contenedores del proyecto Compose como [{id, name, service, state}]."""
    command = ["docker", "ps", "--no-trunc"]
    if all_states:
        command.append("-a")
    command += ["--filter", f"label={COMPOSE_PROJECT_LABEL}={project}"]
    if service:
        command += ["--filter", f"label={COMPOSE_SERVICE_LABEL}={service}"]
    command += ["--format", "{{json .}}"]
    output = run(command).stdout.decode("utf-8")
    containers = []
    for line in output.splitlines():
        if not line.strip():
            continue
        item = json.loads(line)
        containers.append({
            "id": item.get("ID", ""),
            "name": item.get("Names", ""),
            "service": label_value(item.get("Labels", ""), COMPOSE_SERVICE_LABEL),
            "state": item.get("State", ""),
        })
    return sorted(containers, key=lambda item: item["name"])


def label_value(labels: str, key: str) -> str:
    """Extrae una etiqueta del campo ``Labels`` de ``docker ps`` (k=v,k=v)."""
    for pair in labels.split(","):
        name, _, value = pair.partition("=")
        if name == key:
            return value
    return ""


def single_container(project: str, service: str) -> str:
    containers = [item for item in compose_containers(project, service)
                  if item["state"] == "running"]
    if len(containers) != 1:
        raise Lab05Error(f"se esperaba un contenedor {service} en ejecución del proyecto "
                         f"{project} y hay {len(containers)}")
    return containers[0]["id"]


# --------------------------------------------------------------------------
# HTTPS con DPoP
# --------------------------------------------------------------------------

class Origin:
    """Origen HTTPS/WSS con CA propia y dirección de conexión opcional.

    ``connect`` permite conectar a otra dirección (por ejemplo ``127.0.0.1`` en el
    propio servidor) conservando el nombre del origen para SNI, la verificación
    del certificado, ``Host`` y el ``htu`` de DPoP.
    """

    def __init__(self, origin: str, ca_file: Path, connect: str | None = None, timeout=20):
        self.origin = origin.rstrip("/")
        parsed = urlsplit(self.origin)
        if parsed.scheme not in ("https", "wss") or not parsed.hostname or parsed.path:
            raise Lab05Error(f"origen inválido: {origin!r}")
        self.scheme = parsed.scheme
        self.host = parsed.hostname
        self.port = parsed.port or 443
        self.connect_host = connect or self.host
        self.timeout = timeout
        self.context = ssl.create_default_context(cafile=str(ca_file))

    def url(self, path: str) -> str:
        return self.origin + path

    def tls_socket(self):
        raw = socket.create_connection((self.connect_host, self.port), timeout=self.timeout)
        try:
            return self.context.wrap_socket(raw, server_hostname=self.host)
        except Exception:
            raw.close()
            raise

    def request(self, method, path, body=None, headers=None):
        connection = http.client.HTTPSConnection(self.host, self.port, timeout=self.timeout,
                                                 context=self.context)
        connection.sock = self.tls_socket()
        outgoing = dict(headers or {})
        encoded = None
        if body is not None:
            encoded = json.dumps(body)
            outgoing["Content-Type"] = "application/json"
        try:
            connection.request(method, path, body=encoded, headers=outgoing)
            response = connection.getresponse()
            data = response.read()
            content_type = response.getheader("Content-Type", "")
            content = json.loads(data) if data and content_type.startswith("application/json") else data
            return response.status, dict(response.getheaders()), content
        finally:
            connection.close()


class Session:
    """Sesión DPoP de un usuario. Cada llamada firma una prueba nueva."""

    def __init__(self, origin: Origin, installation, token, client, user):
        self.origin, self.installation = origin, installation
        self.token, self.client, self.user = token, client, user

    def headers(self, method, url):
        return {
            "Authorization": "DPoP " + self.token,
            "DPoP": self.installation.proof(method, url, self.token),
            "X-Prometeo-Client": self.client,
        }

    def call(self, method, path, body=None):
        return self.origin.request(method, path, body, self.headers(method, self.origin.url(path)))


def login(origin: Origin, key_dir: Path, name: str, username: str, password: str, client: str):
    installation = Installation(key_dir, name)
    path = "/api/v1/auth/login"
    status, _, body = origin.request("POST", path, {
        "username": username, "password": password, "client": client,
    }, {"DPoP": installation.proof("POST", origin.url(path))})
    if status != 200:
        raise Lab05Error(f"login de {username!r} respondió {status} {error_code(body)}")
    return Session(origin, installation, body["token"], client, body["user"])


def error_code(body) -> str:
    if isinstance(body, dict):
        return str(body.get("error", ""))
    return ""


def expect(response, statuses, step):
    if isinstance(statuses, int):
        statuses = (statuses,)
    if response[0] not in statuses:
        raise Lab05Error(f"{step}: se esperaba {statuses} y llegó {response[0]} {error_code(response[2])}")
    return response[2]


def jwt_claims(token: str) -> dict:
    payload = token.split(".")[1]
    return json.loads(base64.urlsafe_b64decode(payload + "=" * (-len(payload) % 4)))
