#!/usr/bin/env python3
"""Prepara únicamente archivos locales: CA, certificados, JWT y dotenv."""
import argparse
from contextlib import contextmanager
import ipaddress
import json
import os
from pathlib import Path
import re
import secrets
import stat
import subprocess
import sys
import tempfile
from urllib.parse import urlsplit
import uuid

from dev_tls import (extend_catalog_material, extend_operation_material,
                     extend_rabbitmq_material, generate_material,
                     private_directory, write_private)


ROOT = Path(__file__).resolve().parents[2]


def hostname(value):
    if "%" in value:
        raise argparse.ArgumentTypeError("no se admiten zonas IPv6; use una dirección enrutable")
    try:
        return str(ipaddress.ip_address(value))
    except ValueError:
        pass
    labels = value.lower().split(".")
    valid = all(re.fullmatch(r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?", part)
                for part in labels)
    if not valid or len(value) > 253:
        raise argparse.ArgumentTypeError("host debe ser una IP o nombre DNS explícito")
    return value.lower()


def origin(value):
    if not re.fullmatch(r"https?://(?:\[[0-9A-Fa-f:.]+\]|[A-Za-z0-9.-]+)(?::[0-9]{1,5})?", value):
        raise argparse.ArgumentTypeError("origen HTTP(S) exacto, sin path ni credenciales")
    try:
        parsed = urlsplit(value)
        if parsed.scheme not in ("https", "http") or not parsed.hostname:
            raise ValueError()
        hostname(parsed.hostname)
        if parsed.username or parsed.password or parsed.path or parsed.query or parsed.fragment:
            raise ValueError()
        if parsed.port is not None and not 1 <= parsed.port <= 65535:
            raise ValueError()
    except (ValueError, argparse.ArgumentTypeError) as error:
        raise argparse.ArgumentTypeError("origen HTTP(S) exacto, sin path ni credenciales") from error
    return value


def port(value):
    number = int(value)
    if not 1 <= number <= 65535:
        raise argparse.ArgumentTypeError("puerto fuera de 1..65535")
    return number


def arguments():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--host", required=True, action="append", type=hostname,
                        help="IP/DNS explícito; repetible, el primero es el origen API")
    parser.add_argument("--port", type=port, default=8443)
    parser.add_argument("--cors-origin", action="append", type=origin, default=[],
                        help="origen web exacto permitido; repetible, ninguno por defecto")
    parser.add_argument("--output-dir", type=Path, default=ROOT / ".local")
    parser.add_argument("--enable-development-fixtures", action="store_true")
    parser.add_argument("--overwrite", action="store_true",
                        help="rotar TODO conservando material anterior en backups/")
    return parser.parse_args()


def runtime_identity():
    if sys.platform != "linux" or not all(callable(getattr(os, name, None))
                                        for name in ("getuid", "getgid")):
        raise ValueError("esta configuración requiere UID/GID de Linux nativo")
    uid, gid = os.getuid(), os.getgid()
    if uid == 0 or gid == 0:
        raise ValueError("no ejecutar como root ni con grupo root")
    return uid, gid


def configuration(args):
    uid, gid = runtime_identity()
    hosts = list(dict.fromkeys(args.host))
    host = f"[{hosts[0]}]" if ":" in hosts[0] else hosts[0]
    return {
        "version": 1, "hosts": hosts, "port": args.port,
        "public_api_origin": f"https://{host}:{args.port}",
        "cors_origins": list(dict.fromkeys(args.cors_origin)),
        "development_fixtures": args.enable_development_fixtures,
        "runtime_uid": uid, "runtime_gid": gid,
    }


def dotenv_value(value):
    text = str(value)
    if re.fullmatch(r"[A-Za-z0-9_./:@%+=,\[\]-]*", text):
        return text
    return "'" + text.replace("\\", "\\\\").replace("'", "\\'") + "'"


def environment(output, config):
    values = {
        "COMPOSE_PROJECT_NAME": "prometeologin",
        "PROMETEO_LOCAL_DIR": str(output),
        "PROMETEO_ENV": "development",
        "PROMETEO_RUNTIME_UID": config["runtime_uid"],
        "PROMETEO_RUNTIME_GID": config["runtime_gid"],
        "PROMETEO_ENABLE_DEVELOPMENT_FIXTURES": int(config["development_fixtures"]),
        "POSTGRES_PASSWORD": secrets.token_hex(32),
        "PROMETEO_IDENTITY_DB_USER": "prometeo_identity_service",
        "PROMETEO_IDENTITY_DB_PASSWORD": secrets.token_hex(32),
        "PROMETEO_CATALOG_DB_USER": "prometeo_catalog_service",
        "PROMETEO_CATALOG_DB_PASSWORD": secrets.token_hex(32),
        "PROMETEO_OPERATION_DB_USER": "prometeo_operation_service",
        "PROMETEO_OPERATION_DB_PASSWORD": secrets.token_hex(32),
        "PUBLIC_HTTPS_PORT": config["port"],
        "PUBLIC_API_ORIGIN": config["public_api_origin"],
        "PUBLIC_API_AUTHORITY": config["public_api_origin"].removeprefix("https://"),
        "JWT_KEY_ID": "dev-" + secrets.token_hex(8),
        "JWT_ISSUER": "prometeo-identity",
        "DPOP_MAX_AGE_SECONDS": 60,
    }
    return "".join(f"{key}={dotenv_value(value)}\n" for key, value in values.items())


RABBITMQ_USERS = {
    "PROMETEO_RABBITMQ_CLIENT_USER": "prometeo_p1_client",
    "PROMETEO_RABBITMQ_WORKER_USER": "prometeo_p1_worker",
}
RABBITMQ_PASSWORDS = (
    "PROMETEO_RABBITMQ_CLIENT_PASSWORD",
    "PROMETEO_RABBITMQ_WORKER_PASSWORD",
)


def rabbitmq_credentials():
    values = [
        ("PROMETEO_RABBITMQ_CLIENT_USER", RABBITMQ_USERS["PROMETEO_RABBITMQ_CLIENT_USER"]),
        ("PROMETEO_RABBITMQ_CLIENT_PASSWORD", secrets.token_hex(16)),
        ("PROMETEO_RABBITMQ_WORKER_USER", RABBITMQ_USERS["PROMETEO_RABBITMQ_WORKER_USER"]),
        ("PROMETEO_RABBITMQ_WORKER_PASSWORD", secrets.token_hex(16)),
    ]
    return "".join(f"{key}={value}\n" for key, value in values)


def require_broker_credentials(path):
    if path.is_symlink() or not path.is_file() or stat.S_IMODE(path.stat().st_mode) != 0o600:
        raise ValueError("credenciales del broker no privadas; no se sobrescriben")
    lines = path.read_text().splitlines()
    try:
        values = dict(line.split("=", 1) for line in lines)
    except ValueError as error:
        raise ValueError("credenciales del broker con formato inesperado; no se sobrescriben") from error
    if len(lines) != 4 or set(values) != set(RABBITMQ_USERS) | set(RABBITMQ_PASSWORDS):
        raise ValueError("credenciales del broker con formato inesperado; no se sobrescriben")
    for key, user in RABBITMQ_USERS.items():
        if values[key] != user:
            raise ValueError("credenciales del broker con usuario inesperado; no se sobrescriben")
    for key in RABBITMQ_PASSWORDS:
        if not re.fullmatch(r"[0-9a-f]{32}", values[key]):
            raise ValueError("credenciales del broker con secreto inválido; no se sobrescriben")
    if values[RABBITMQ_PASSWORDS[0]] == values[RABBITMQ_PASSWORDS[1]]:
        raise ValueError("credenciales del broker con secretos repetidos; no se sobrescriben")


def extend_rabbitmq_credentials(output):
    folder = output / "rabbitmq"
    if folder.exists() or folder.is_symlink():
        if (folder.is_symlink() or not folder.is_dir()
                or stat.S_IMODE(folder.stat().st_mode) != 0o700):
            raise ValueError("directorio de credenciales del broker no privado; no se sobrescribe")
    else:
        private_directory(folder)
    credentials = folder / "credentials.env"
    if credentials.exists() or credentials.is_symlink():
        require_broker_credentials(credentials)
    else:
        write_private(credentials, rabbitmq_credentials())


def expected_files():
    files = ["dev.env", "manifest.json", "ca/private.key", "ca/ca.crt",
             "jwt/private.pem", "nginx/cors_origins.conf"]
    for service in ("gateway", "identity", "postgres", "operation"):
        files.extend(f"tls/{service}/{name}" for name in
                     (f"{service}.crt", f"{service}.key", "ca.crt"))
    return files


def additive_files():
    """Extended material may be absent in a directory prepared earlier."""
    return [f"tls/operation/{name}" for name in
            ("operation.crt", "operation.key", "ca.crt")]


def can_reuse(output, config, overwrite):
    entries = [path for path in output.iterdir() if path.name != ".prepare.lock"]
    if not entries:
        return False
    manifest = output / "manifest.json"
    if not manifest.is_file():
        raise ValueError("directorio no reconocido: no se modifica; use otro --output-dir")
    existing = json.loads(manifest.read_text())
    if overwrite:
        return False
    if existing != config:
        raise ValueError("configuración distinta; no se sobrescribe (rotación explícita: --overwrite)")
    missing = [name for name in expected_files() if not (output / name).is_file()]
    if any(name not in additive_files() for name in missing):
        raise ValueError("material incompleto; no se repara ni rota sin --overwrite")
    for name in expected_files():
        path = output / name
        if not path.exists():
            continue  # Additive material is created by extend_* below.
        if path.is_symlink() or stat.S_IMODE(path.stat().st_mode) != 0o600:
            raise ValueError("material existente no privado; revisar permisos/enlaces manualmente")
    return True


@contextmanager
def preparation_lock(output):
    lock = output / ".prepare.lock"
    descriptor = os.open(lock, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    os.close(descriptor)
    try:
        yield
    finally:
        lock.unlink()


def install_material(staging, output, overwrite):
    existing = [path for path in output.iterdir()
                if path.name not in (staging.name, ".prepare.lock", "backups")]
    if existing and overwrite:
        backup = private_directory(output / "backups" / uuid.uuid4().hex)
        for path in existing:
            path.rename(backup / path.name)
    for path in staging.iterdir():
        path.rename(output / path.name)


def prepare(args):
    os.umask(0o077)
    config = configuration(args)
    if args.output_dir.is_symlink():
        raise ValueError("output-dir no puede ser un enlace simbólico")
    output = args.output_dir.absolute()
    if output.exists() and stat.S_IMODE(output.stat().st_mode) != 0o700:
        raise ValueError("directorio existente no privado; no se cambian sus permisos")
    output = private_directory(output)
    with preparation_lock(output):
        if can_reuse(output, config, args.overwrite):
            extend_catalog_material(output)
            extend_operation_material(output)
            extend_rabbitmq_material(output)
            extend_rabbitmq_credentials(output)
            print(f"Material existente conservado: {output / 'dev.env'}")
            return
        with tempfile.TemporaryDirectory(prefix=".prepare-", dir=output) as temporary:
            staging = Path(temporary)
            generate_material(staging, config["hosts"])
            private_directory(staging / "nginx")
            private_directory(staging / "rabbitmq")
            cors = "".join(f'"{value}" "{value}";\n' for value in config["cors_origins"])
            write_private(staging / "nginx/cors_origins.conf", cors)
            write_private(staging / "rabbitmq/credentials.env", rabbitmq_credentials())
            write_private(staging / "dev.env", environment(output, config))
            write_private(staging / "manifest.json", json.dumps(config, indent=2) + "\n")
            install_material(staging, output, args.overwrite)
    print(f"Preparado: {output / 'dev.env'} (no se inició ningún servicio)")


def main():
    args = arguments()
    try:
        prepare(args)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        raise SystemExit(f"No se preparó el entorno: {error}") from error


if __name__ == "__main__":
    main()
