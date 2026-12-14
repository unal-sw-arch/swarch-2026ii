#!/usr/bin/env python3
"""Provisiona exclusivamente el laboratorio propuesto P2b; no inicia servicios.

Uso (solo sobre un proyecto propio, nuevo y aislado, preparado por el operador):
  python3 -B scripts/local/provision_identity_amqp.py \\
    --local-dir /ruta/preparada --project-name proyecto-propio \\
    --credentials-file /ruta/privada/p2b.env [--dry-run]

El archivo explícito, regular y 0600 contiene exactamente:
  PROMETEO_P2B_CLIENT_USER=prometeo_p2b_client
  PROMETEO_P2B_CLIENT_PASSWORD=<32 hex minúsculos>
  PROMETEO_P2B_WORKER_USER=prometeo_p2b_worker
  PROMETEO_P2B_WORKER_PASSWORD=<32 hex minúsculos distintos>

No genera, muestra ni reutiliza secretos de P1. Los secretos llegan por stdin
al contenedor usando el transporte de provision_rabbitmq.py. --dry-run valida
configuración/credenciales y muestra el plan offline, sin Docker ni efectos.
La importación aditiva de service_definitions.json se repite de forma
idempotente; ante incompatibilidad del broker se detiene, nunca borra colas.
No toca guest, usuarios P1, otros vhosts, Compose, servicios ni volúmenes.
La topología incluye, además de P2b, el exchange y la cola de revocación de
sesión: el worker puede publicar el evento y el usuario de realtime leer su
cola preprovisionada, sin ampliar otras ACL. Códigos: 0 correcto,
2 configuración/argumentos/credenciales, 4 broker.
No acredita integración real, entrega garantizada, outbox ni posesión WSS.
"""
import argparse
import json
from pathlib import Path
import re
import stat
import sys

import provision_rabbitmq as transport

ROOT = Path(__file__).resolve().parents[2]
DEFINITIONS = ROOT / "infrastructure/rabbitmq/service_definitions.json"
VHOST = "prometeo-p2b-lab"
CLIENT, WORKER = "prometeo_p2b_client", "prometeo_p2b_worker"
PERMISSIONS = {
    CLIENT: ("^$", r"^prometeo\.p2b\.session\.request$",
             r"^(prometeo\.p2b\.session\.reply\.q|prometeo\.identity\.session\.revoked\.q)$"),
    WORKER: ("^$",
             r"^(prometeo\.p2b\.session\.(request|reply)|prometeo\.identity\.session\.events)$",
             r"^prometeo\.p2b\.session\.request\.q$"),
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
            raise ValueError("falta archivo regular de credenciales P2b")
        if stat.S_IMODE(path.stat().st_mode) != 0o600:
            raise ValueError("credenciales P2b requieren modo 0600")
        pairs = [line.split("=", 1) for line in path.read_text().splitlines() if line]
    except (OSError, UnicodeError) as error:
        raise ValueError("no se pudieron leer las credenciales P2b") from error
    if any(len(pair) != 2 for pair in pairs):
        raise ValueError("formato de credenciales P2b inválido")
    values = dict(pairs)
    keys = {f"PROMETEO_P2B_{role}_{field}"
            for role in ("CLIENT", "WORKER") for field in ("USER", "PASSWORD")}
    if len(values) != len(pairs) or set(values) != keys:
        raise ValueError("claves de credenciales P2b incompletas o inesperadas")
    accounts = {}
    for role, user in (("CLIENT", CLIENT), ("WORKER", WORKER)):
        if values[f"PROMETEO_P2B_{role}_USER"] != user:
            raise ValueError("usuario P2b inesperado")
        secret = values[f"PROMETEO_P2B_{role}_PASSWORD"]
        if not re.fullmatch(r"[0-9a-f]{32}", secret):
            raise ValueError("secreto P2b inválido")
        accounts[user] = secret
    if len(set(accounts.values())) != 2:
        raise ValueError("los secretos P2b deben ser distintos")
    return accounts


class IdentityBroker(transport.RabbitmqBroker):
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
        self._text(["sh", "-c", IMPORT_SCRIPT, "p2b-import"], json.dumps(topology))


def report(topology):
    print("Plan P2b (dry-run offline, sin efectos):")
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
        raise ValueError("no se pudieron leer las definiciones P2b") from error
    if args.dry_run:
        report(topology)
        return 0
    broker = IdentityBroker(config, runner)
    broker.ping()
    broker.import_topology(topology)
    provision_users(broker, accounts)
    print("Provisionado P2b: topología importada, usuarios y ACL sincronizados")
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
        print("Configuración inválida: revisar Compose, dev.env y credenciales P2b "
              "(archivo regular 0600 con las cuatro claves documentadas).", file=sys.stderr)
        return 2
    except (transport.BrokerError, OSError):
        print("Broker no disponible u operación fallida; detener y comprobar Docker/RabbitMQ, "
              "no interpretar como contraseña incorrecta.", file=sys.stderr)
        return 4


if __name__ == "__main__":
    sys.exit(main())
