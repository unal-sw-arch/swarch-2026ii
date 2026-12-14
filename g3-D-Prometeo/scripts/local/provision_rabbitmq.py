#!/usr/bin/env python3
"""Provisiona usuarios y ACL de laboratorio de RabbitMQ (P1).

Requisitos: `.local/` preparado por `scripts/local/prepare_dev.py` (dev.env y
rabbitmq/credentials.env en 0600) y `rabbitmq` ya arrancado por el operador;
no arranca contenedores ni descarga imágenes. Uso:

  python3 -B scripts/local/provision_rabbitmq.py [--dry-run | --check]

`--dry-run` muestra el plan sin efectos; `--check` verifica sin modificar y
sale con 5 ante diferencias; sin flags aplica. Ejecuta `rabbitmqctl` con
`docker compose exec -T rabbitmq`: Compose resuelve servicio, proyecto y
contexto, mientras que `docker exec` exigiría adivinar el nombre real del
contenedor. El proyecto sale de COMPOSE_PROJECT_NAME (dev.env) o del `name:`
del Compose, validado antes de usarlo.

Idempotente y acotado a prometeo-p1-lab: crea vhost/usuarios si faltan,
sincroniza la contraseña solo si `rabbitmqctl authenticate_user` falla, deja
tags vacíos, fija los permisos exactos y borra `guest`; no toca otros
vhosts, usuarios, colas ni políticas. Las contraseñas llegan al contenedor
por stdin y no aparecen en la orden de Docker, stdout ni errores.

Códigos: 0 correcto, 2 configuración/argumentos, 3 credenciales, 4 broker,
5 diferencias. No es aceptación hasta probarse con el broker real: la
integración solo corre con PROMETEO_RABBITMQ_IT=1.
"""
import argparse
from collections import namedtuple
from dataclasses import dataclass
from pathlib import Path
import re
import stat
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
EXIT_OK, EXIT_CONFIG, EXIT_CREDENTIALS, EXIT_BROKER, EXIT_MISMATCH = 0, 2, 3, 4, 5
VHOST = "prometeo-p1-lab"
CLIENT, WORKER = "prometeo_p1_client", "prometeo_p1_worker"
ACCOUNTS = (CLIENT, WORKER)
CREDENTIAL_KEYS = {
    "PROMETEO_RABBITMQ_CLIENT_USER": (CLIENT, False),
    "PROMETEO_RABBITMQ_CLIENT_PASSWORD": (CLIENT, True),
    "PROMETEO_RABBITMQ_WORKER_USER": (WORKER, False),
    "PROMETEO_RABBITMQ_WORKER_PASSWORD": (WORKER, True),
}
PERMISSIONS = {
    CLIENT: ("^$", r"^(prometeo\.p1\.lab\.topic|prometeo\.p1\.lab\.rpc\.request)$",
             r"^prometeo\.p1\.lab\.rpc\.reply\.q$"),
    WORKER: ("^$", r"^prometeo\.p1\.lab\.rpc\.reply$",
             r"^(prometeo\.p1\.lab\.smoke|prometeo\.p1\.lab\.rpc\.request\.q)$"),
}
SECRET_SCRIPT = 'IFS= read -r value || exit 64; exec rabbitmqctl "$1" "$2" "$value"'
HEADERS = {"user", "name", "vhost", "configure", "write", "read"}


class CredentialsError(Exception):
    """Credenciales ausentes, inseguras o inválidas; nunca incluye secretos."""


class BrokerError(Exception):
    """`docker compose exec` o `rabbitmqctl` fallaron; el mensaje va redactado."""


@dataclass(frozen=True)
class Settings:
    compose_file: Path
    env_file: Path
    project: str
    credentials: Path


@dataclass(frozen=True)
class Step:
    command: str
    target: str
    detail: str = ""


def read_credentials(path):
    if path.is_symlink() or not path.is_file():
        raise CredentialsError(f"falta el archivo de credenciales {path}")
    mode = stat.S_IMODE(path.stat().st_mode)
    if mode & 0o077:
        raise CredentialsError(f"permisos {mode:o} en {path}; se requiere 0600")
    try:
        lines = path.read_text().splitlines()
    except (OSError, UnicodeDecodeError) as error:
        raise CredentialsError(f"no se pudo leer {path}") from error
    pairs = [line.split("=", 1) for line in lines if line]
    if any(len(pair) != 2 for pair in pairs):
        raise CredentialsError(f"formato inesperado en {path}")
    values = dict(pairs)
    if len(values) != len(pairs) or set(values) != set(CREDENTIAL_KEYS):
        raise CredentialsError(f"claves inesperadas en {path}")
    for key, (user, is_secret) in CREDENTIAL_KEYS.items():
        if is_secret and not re.fullmatch(r"[0-9a-f]{32}", values[key]):
            raise CredentialsError(f"secreto inválido para {user}")
        if not is_secret and values[key] != user:
            raise CredentialsError(f"usuario inesperado en {key}")
    secrets = {user: values[key] for key, (user, is_secret) in CREDENTIAL_KEYS.items()
               if is_secret}
    if len(set(secrets.values())) != len(ACCOUNTS):
        raise CredentialsError("secretos repetidos entre usuarios")
    return secrets


def declared_project(compose_file):
    match = re.search(r"^name:\s*([A-Za-z0-9][A-Za-z0-9_-]*)\s*$",
                      compose_file.read_text(), re.MULTILINE)
    return match.group(1) if match else ""


def settings(args):
    """Resuelve rutas y proyecto; no lee secretos."""
    compose_file = args.compose_file.absolute()
    local_dir = args.local_dir.absolute()
    env_file = local_dir / "dev.env"
    if not compose_file.is_file():
        raise ValueError(f"no existe el Compose {compose_file}")
    if not env_file.is_file():
        raise ValueError(f"falta {env_file}; ejecute scripts/local/prepare_dev.py")
    declared = re.search(r"^COMPOSE_PROJECT_NAME=(\S*)$", env_file.read_text(), re.MULTILINE)
    project = (args.project_name or (declared.group(1) if declared else "")
               or declared_project(compose_file) or "prometeologin")
    if not re.fullmatch(r"[a-z0-9][a-z0-9_-]*", project):
        raise ValueError("project-name solo admite minúsculas, dígitos, '-' y '_'")
    return Settings(compose_file, env_file, project, local_dir / "rabbitmq/credentials.env")


class RabbitmqBroker:
    """Única capa que conoce el transporte; los secretos solo van por stdin."""

    def __init__(self, config, runner):
        self.config = config
        self.runner = runner

    def _raw(self, payload, stdin=None):
        prefix = ["docker", "compose", "--file", str(self.config.compose_file),
                  "--env-file", str(self.config.env_file),
                  "--project-name", self.config.project, "exec", "-T", "rabbitmq"]
        return self.runner(prefix + payload, stdin)

    def _text(self, payload, stdin=None, secret=None):
        result = self._raw(payload, stdin)
        if result.returncode:
            message = (result.stderr or result.stdout).strip()
            if secret:
                message = message.replace(secret, "<oculto>")
            last = message.splitlines()[-1][:200] if message else ""
            raise BrokerError(last or f"código {result.returncode}")
        return result.stdout

    def _ctl(self, *argv):
        return self._text(["rabbitmqctl", *argv])
    def _secret_ctl(self, command, user, secret):
        return self._text(["sh", "-c", SECRET_SCRIPT, "provision", command, user],
                          secret + "\n", secret)

    @staticmethod
    def _rows(text):
        rows = [line.split("\t") for line in text.splitlines() if line]
        return [row for row in rows if row[0] not in HEADERS]
    def vhosts(self):
        text = self._ctl("list_vhosts", "-q", "--no-table-headers")
        return {row[0] for row in self._rows(text)}
    def users(self):
        text = self._ctl("list_users", "-q", "--no-table-headers")
        return {row[0]: row[1] if len(row) > 1 else "" for row in self._rows(text)}
    def permissions(self, vhost):
        text = self._ctl("list_permissions", "-p", vhost, "-q", "--no-table-headers")
        return {row[0]: tuple(row[1:4]) for row in self._rows(text)}

    def authenticate(self, user, secret):
        result = self._raw(["sh", "-c", SECRET_SCRIPT, "provision",
                            "authenticate_user", user], secret + "\n")
        return result.returncode == 0
    def add_vhost(self, name):
        self._ctl("add_vhost", name)
    def add_user(self, user, secret):
        self._secret_ctl("add_user", user, secret)
    def change_password(self, user, secret):
        self._secret_ctl("change_password", user, secret)
    def set_user_tags(self, user):
        self._ctl("set_user_tags", user)
    def set_permissions(self, vhost, user, configure, write, read):
        self._ctl("set_permissions", "-p", vhost, user, configure, write, read)
    def delete_user(self, user):
        self._ctl("delete_user", user)


State = namedtuple("State", "vhosts users permissions passwords")


def observe(broker, accounts, verify):
    vhosts, users = broker.vhosts(), broker.users()
    permissions = broker.permissions(VHOST) if VHOST in vhosts else {}
    if verify:
        passwords = {user: broker.authenticate(user, secret)
                     for user, secret in accounts.items() if user in users}
    else:
        passwords = {user: None for user in users if user in ACCOUNTS}
    return State(frozenset(vhosts), users, permissions, passwords)


def user_steps(user, state):
    if user not in state.users:
        return [Step("add_user", user, "usuario ausente")]
    steps = []
    if state.passwords.get(user) is not True:
        detail = ("contraseña no verificada en --dry-run"
                  if state.passwords.get(user) is None else "contraseña distinta")
        steps.append(Step("change_password", user, detail))
    if state.users[user].strip(" []"):
        steps.append(Step("set_user_tags", user, "dejar tags vacíos"))
    return steps


def plan(state):
    """Acciones mínimas para converger; no ejecuta nada."""
    steps = [] if VHOST in state.vhosts else [Step("add_vhost", VHOST)]
    for user in ACCOUNTS:
        steps.extend(user_steps(user, state))
        if state.permissions.get(user) != PERMISSIONS[user]:
            steps.append(Step("set_permissions", user, " ".join(PERMISSIONS[user])))
    if "guest" in state.users:
        steps.append(Step("delete_user", "guest", "usuario por defecto no aprobado"))
    return steps


def perform(broker, step, accounts):
    if step.command == "add_vhost":
        broker.add_vhost(step.target)
    elif step.command == "add_user":
        broker.add_user(step.target, accounts[step.target])
    elif step.command == "change_password":
        broker.change_password(step.target, accounts[step.target])
    elif step.command == "set_user_tags":
        broker.set_user_tags(step.target)
    elif step.command == "set_permissions":
        broker.set_permissions(VHOST, step.target, *PERMISSIONS[step.target])
    elif step.command == "delete_user":
        broker.delete_user(step.target)


def report(title, steps):
    print(title)
    lines = [f"  {step.command} {step.target}" + (f" ({step.detail})" if step.detail else "")
             for step in steps]
    print("\n".join(lines) or "  sin cambios")


def run(args, runner):
    config = settings(args)
    accounts = read_credentials(config.credentials)
    broker = RabbitmqBroker(config, runner)
    steps = plan(observe(broker, accounts, verify=not args.dry_run))
    if args.dry_run:
        report("Plan (dry-run, sin efectos):", steps)
        return EXIT_OK
    if args.check:
        report("Diferencias detectadas:" if steps else "Sin diferencias:", steps)
        return EXIT_MISMATCH if steps else EXIT_OK
    for step in steps:
        perform(broker, step, accounts)
    report("Provisionado:" if steps else "Sin cambios:", steps)
    return EXIT_OK


def run_command(argv, stdin=None):
    return subprocess.run(argv, input=stdin, text=True, capture_output=True, check=False)


def arguments(argv=None):
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--local-dir", type=Path, default=ROOT / ".local",
                        help="directorio preparado por prepare_dev (por defecto .local/)")
    parser.add_argument("--compose-file", type=Path, default=ROOT / "docker-compose.yml",
                        help="Compose declarado (por defecto docker-compose.yml)")
    parser.add_argument("--project-name",
                        help="proyecto Compose; por defecto COMPOSE_PROJECT_NAME de dev.env")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--dry-run", action="store_true",
                      help="muestra las acciones y no modifica nada")
    mode.add_argument("--check", action="store_true",
                      help="verifica sin modificar; sale con 5 si hay diferencias")
    return parser.parse_args(argv)


def main(argv=None, runner=None):
    args = arguments(argv)
    try:
        return run(args, runner or run_command)
    except CredentialsError as error:
        print(f"No se provisionó: {error}", file=sys.stderr)
        return EXIT_CREDENTIALS
    except ValueError as error:
        print(f"Configuración inválida: {error}", file=sys.stderr)
        return EXIT_CONFIG
    except (BrokerError, OSError) as error:
        print(f"Broker no disponible o Docker falló: {error}", file=sys.stderr)
        return EXIT_BROKER


if __name__ == "__main__":
    sys.exit(main())
