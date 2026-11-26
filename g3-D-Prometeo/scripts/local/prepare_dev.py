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

from dev_tls import (add_service_material, extend_catalog_material,
                     extend_operation_material, extend_rabbitmq_material,
                     extend_realtime_material, generate_material,
                     private_directory, reissue_service, write_private)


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
                        help="IP/DNS explícito; repetible, el primero es el origen API/WSS")
    parser.add_argument("--port", type=port, default=8443)
    parser.add_argument("--realtime-port", type=port, default=9443,
                        help="puerto externo WSS directo")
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


def loopback_host(value):
    if value == "localhost":
        return True
    try:
        return ipaddress.ip_address(value).is_loopback
    except ValueError:
        return False


def configuration(args):
    uid, gid = runtime_identity()
    hosts = list(dict.fromkeys(args.host))
    host = f"[{hosts[0]}]" if ":" in hosts[0] else hosts[0]
    return {
        "version": 2, "hosts": hosts, "port": args.port,
        "realtime_port": args.realtime_port,
        "public_api_origin": f"https://{host}:{args.port}",
        "public_realtime_origin": f"wss://{host}:{args.realtime_port}",
        "realtime_bind": "127.0.0.1" if loopback_host(hosts[0]) else "0.0.0.0",
        "cors_origins": list(dict.fromkeys(args.cors_origin)),
        "development_fixtures": args.enable_development_fixtures,
        "runtime_uid": uid, "runtime_gid": gid,
    }


def manifest_config(existing):
    """Migrate a v1 manifest (no WSS fields) to the current fingerprint."""
    version = existing.get("version")
    if version == 2:
        return existing
    if version != 1:
        raise ValueError("manifiesto desconocido; revisar antes de continuar")
    hosts = list(existing["hosts"])
    host = f"[{hosts[0]}]" if ":" in hosts[0] else hosts[0]
    return {
        "version": 2, "hosts": hosts, "port": existing["port"],
        "realtime_port": 9443,
        "public_api_origin": f"https://{host}:{existing['port']}",
        "public_realtime_origin": f"wss://{host}:9443",
        "realtime_bind": "127.0.0.1" if loopback_host(hosts[0]) else "0.0.0.0",
        "cors_origins": list(existing.get("cors_origins", [])),
        "development_fixtures": bool(existing["development_fixtures"]),
        "runtime_uid": existing["runtime_uid"],
        "runtime_gid": existing["runtime_gid"],
    }


def normalize_host(host):
    try:
        return str(ipaddress.ip_address(host))
    except ValueError:
        return host.lower()


def certificate_hosts(output, service):
    certificate = output / "tls" / service / f"{service}.crt"
    text = subprocess.check_output([
        "openssl", "x509", "-in", str(certificate), "-noout", "-ext",
        "subjectAltName",
    ], text=True)
    return {normalize_host(name.strip())
            for name in re.findall(r"(?:DNS|IP Address):([^,\n]+)", text)}


def certificate_covers(output, service, hosts):
    return {normalize_host(host) for host in hosts} <= certificate_hosts(
        output, service)


def dotenv_value(value):
    text = str(value)
    if re.fullmatch(r"[A-Za-z0-9_./:@%+=,\[\]-]*", text):
        return text
    return "'" + text.replace("\\", "\\\\").replace("'", "\\'") + "'"


def public_environment(output, config):
    return {
        "COMPOSE_PROJECT_NAME": "prometeologin",
        "PROMETEO_LOCAL_DIR": str(output),
        "PROMETEO_ENV": "development",
        "PROMETEO_RUNTIME_UID": config["runtime_uid"],
        "PROMETEO_RUNTIME_GID": config["runtime_gid"],
        "PROMETEO_ENABLE_DEVELOPMENT_FIXTURES": int(config["development_fixtures"]),
        "PUBLIC_HTTPS_PORT": config["port"],
        "PUBLIC_API_ORIGIN": config["public_api_origin"],
        "PUBLIC_API_AUTHORITY": config["public_api_origin"].removeprefix("https://"),
        "REALTIME_HTTPS_PORT": config["realtime_port"],
        "REALTIME_HTTPS_BIND": config["realtime_bind"],
        "REALTIME_PUBLIC_ORIGIN": config["public_realtime_origin"],
    }


def environment(output, config):
    values = public_environment(output, config)
    values.update({
        "POSTGRES_PASSWORD": secrets.token_hex(32),
        "PROMETEO_IDENTITY_DB_USER": "prometeo_identity_service",
        "PROMETEO_IDENTITY_DB_PASSWORD": secrets.token_hex(32),
        "PROMETEO_CATALOG_DB_USER": "prometeo_catalog_service",
        "PROMETEO_CATALOG_DB_PASSWORD": secrets.token_hex(32),
        "PROMETEO_OPERATION_DB_USER": "prometeo_operation_service",
        "PROMETEO_OPERATION_DB_PASSWORD": secrets.token_hex(32),
        "JWT_KEY_ID": "dev-" + secrets.token_hex(8),
        "JWT_ISSUER": "prometeo-identity",
        "DPOP_MAX_AGE_SECONDS": 60,
    })
    return "".join(f"{key}={dotenv_value(value)}\n" for key, value in values.items())


def update_environment(output, config):
    """Rewrite only derived keys; every existing secret is preserved."""
    path = output / "dev.env"
    wanted = public_environment(output, config)
    result, seen = [], set()
    for line in path.read_text().splitlines():
        key, separator, _ = line.partition("=")
        if separator and key in wanted:
            result.append(f"{key}={dotenv_value(wanted[key])}")
            seen.add(key)
        else:
            result.append(line)
    result.extend(f"{key}={dotenv_value(value)}"
                  for key, value in wanted.items() if key not in seen)
    write_private(path, "\n".join(result) + "\n")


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


P2B_USERS = {"CLIENT": "prometeo_p2b_client", "WORKER": "prometeo_p2b_worker"}
OPERATION_USERS = {
    "PUBLISHER": "prometeo_operation_publisher",
    "CONSUMER": "prometeo_operation_events",
    "SERVICE": "prometeo_operation_service",
    "REALTIME": "prometeo_operation_realtime",
    "CATALOG_PUBLISHER": "prometeo_catalog_publisher",
    "CATALOG_CONSUMER": "prometeo_operation_catalog",
    "REPORTS_CONSUMER": "prometeo_reports_consumer",
}
OPERATION_PREFIX = "PROMETEO_OPERATION"
INTEGRATION_PREFIXES = ("IDENTITY", "OPERATION", "REALTIME",
                        "REALTIME_OPERATION", "OPERATION_PERMISSIONS",
                        "CATALOG", "OPERATION_CATALOG", "REPORTS")
P2B_URL = "amqps://rabbitmq:5671/prometeo-p2b-lab"
OPERATION_URL = "amqps://rabbitmq:5671/prometeo-operation-lab"
RABBITMQ_CA = "/run/tls-rabbitmq/ca.crt"
CATALOG_CA = "/run/tls/ca.crt"
FIELDS = ("USER", "PASSWORD")
REPORTS_MONGO_ROOT_USER = "prometeo_reports_root"
REPORTS_MONGO_USER = "prometeo_reports_service"
REPORTS_MONGO_DATABASE = "prometeo_reports"
REPORTS_MONGO_FIELDS = ("ROOT_USER", "ROOT_PASSWORD", "USER", "PASSWORD",
                        "DATABASE", "URL")
REPORTS_MONGO_KEYS = {f"REPORTS_MONGO_{field}" for field in REPORTS_MONGO_FIELDS}


def account_keys(prefix, users):
    return {f"{prefix}_{role}_{field}" for role in users for field in FIELDS}


def valid_secret(value):
    return isinstance(value, str) and re.fullmatch(r"[0-9a-f]{32}", value) is not None


def complete_account_credentials(values, prefix, users, preferred, label):
    """Fill only absent roles, preserving every existing key and secret."""
    completed = dict(values)
    used = {completed[f"{prefix}_{role}_PASSWORD"]
            for role in users if f"{prefix}_{role}_PASSWORD" in completed}
    for role, user in users.items():
        user_key = f"{prefix}_{role}_USER"
        password_key = f"{prefix}_{role}_PASSWORD"
        if user_key in completed:
            continue
        secret = (preferred or {}).get(role)
        if secret is not None:
            if not valid_secret(secret) or secret in used:
                raise ValueError(f"credenciales {label} con secreto inválido o repetido; "
                                 "no se sobrescriben")
        else:
            while True:
                secret = secrets.token_hex(16)
                if secret not in used:
                    break
        completed[user_key] = user
        completed[password_key] = secret
        used.add(secret)
    return completed


def validate_account_values(values, prefix, users, label, required):
    if not set(values) <= account_keys(prefix, users):
        raise ValueError(f"credenciales {label} con claves inesperadas; no se sobrescriben")
    present = {}
    for role, expected_user in users.items():
        user_key = f"{prefix}_{role}_USER"
        password_key = f"{prefix}_{role}_PASSWORD"
        if (user_key in values) != (password_key in values):
            raise ValueError(f"credenciales {label} incompletas; no se sobrescriben")
        if user_key not in values:
            continue
        if values[user_key] != expected_user:
            raise ValueError(f"credenciales {label} con usuario inesperado; no se sobrescriben")
        if not valid_secret(values[password_key]):
            raise ValueError(f"credenciales {label} con secreto inválido; no se sobrescriben")
        present[role] = values[password_key]
    if any(role not in present for role in required):
        raise ValueError(f"credenciales {label} incompletas; no se sobrescriben")
    if len(set(present.values())) != len(present):
        raise ValueError(f"credenciales {label} con secretos repetidos; no se sobrescriben")
    return present


def p2b_credentials():
    return {
        "PROMETEO_P2B_CLIENT_USER": P2B_USERS["CLIENT"],
        "PROMETEO_P2B_CLIENT_PASSWORD": secrets.token_hex(16),
        "PROMETEO_P2B_WORKER_USER": P2B_USERS["WORKER"],
        "PROMETEO_P2B_WORKER_PASSWORD": secrets.token_hex(16),
    }


def operation_credentials(preferred=None):
    return complete_account_credentials({}, OPERATION_PREFIX, OPERATION_USERS,
                                        preferred, "de operación")


def integration_credentials(p2b, operation, mongo):
    worker = p2b["PROMETEO_P2B_WORKER_PASSWORD"]
    publisher = operation["PROMETEO_OPERATION_PUBLISHER_PASSWORD"]
    service = operation["PROMETEO_OPERATION_SERVICE_PASSWORD"]
    realtime = operation["PROMETEO_OPERATION_REALTIME_PASSWORD"]
    catalog_publisher = operation["PROMETEO_OPERATION_CATALOG_PUBLISHER_PASSWORD"]
    catalog_consumer = operation["PROMETEO_OPERATION_CATALOG_CONSUMER_PASSWORD"]
    reports_consumer = operation["PROMETEO_OPERATION_REPORTS_CONSUMER_PASSWORD"]
    values = {
        "IDENTITY_RABBITMQ_URL": P2B_URL,
        "IDENTITY_RABBITMQ_USER": P2B_USERS["WORKER"],
        "IDENTITY_RABBITMQ_PASSWORD": worker,
        "IDENTITY_RABBITMQ_TLS_CA": RABBITMQ_CA,
        "OPERATION_RABBITMQ_URL": OPERATION_URL,
        "OPERATION_RABBITMQ_USER": OPERATION_USERS["PUBLISHER"],
        "OPERATION_RABBITMQ_PASSWORD": publisher,
        "OPERATION_RABBITMQ_TLS_CA": RABBITMQ_CA,
        "REALTIME_RABBITMQ_URL": P2B_URL,
        "REALTIME_RABBITMQ_USER": P2B_USERS["CLIENT"],
        "REALTIME_RABBITMQ_PASSWORD": p2b["PROMETEO_P2B_CLIENT_PASSWORD"],
        "REALTIME_RABBITMQ_TLS_CA": RABBITMQ_CA,
        "REALTIME_OPERATION_RABBITMQ_URL": OPERATION_URL,
        "REALTIME_OPERATION_RABBITMQ_USER": OPERATION_USERS["REALTIME"],
        "REALTIME_OPERATION_RABBITMQ_PASSWORD": realtime,
        "REALTIME_OPERATION_RABBITMQ_TLS_CA": RABBITMQ_CA,
        "OPERATION_PERMISSIONS_RABBITMQ_URL": OPERATION_URL,
        "OPERATION_PERMISSIONS_RABBITMQ_USER": OPERATION_USERS["SERVICE"],
        "OPERATION_PERMISSIONS_RABBITMQ_PASSWORD": service,
        "OPERATION_PERMISSIONS_RABBITMQ_TLS_CA": RABBITMQ_CA,
        # Catálogo publica sus eventos con la CA ya montada en /run/tls; no
        # necesita otro bind. Operación consume la cola con el usuario nuevo.
        "CATALOG_RABBITMQ_URL": OPERATION_URL,
        "CATALOG_RABBITMQ_USER": OPERATION_USERS["CATALOG_PUBLISHER"],
        "CATALOG_RABBITMQ_PASSWORD": catalog_publisher,
        "CATALOG_RABBITMQ_TLS_CA": CATALOG_CA,
        "OPERATION_CATALOG_RABBITMQ_URL": OPERATION_URL,
        "OPERATION_CATALOG_RABBITMQ_USER": OPERATION_USERS["CATALOG_CONSUMER"],
        "OPERATION_CATALOG_RABBITMQ_PASSWORD": catalog_consumer,
        "OPERATION_CATALOG_RABBITMQ_TLS_CA": RABBITMQ_CA,
        "REPORTS_RABBITMQ_URL": OPERATION_URL,
        "REPORTS_RABBITMQ_USER": OPERATION_USERS["REPORTS_CONSUMER"],
        "REPORTS_RABBITMQ_PASSWORD": reports_consumer,
        "REPORTS_RABBITMQ_TLS_CA": RABBITMQ_CA,
    }
    values.update(mongo)
    return values


def mongo_url(user, password, database):
    return (f"mongodb://{user}:{password}@mongo:27017/{database}"
            f"?authSource={database}")


def reports_mongo_credentials(preferred=None):
    """Preserve complete existing secrets; never print or rotate them."""
    preferred = preferred or {}
    used = set()
    secrets_by_field = {}
    for field, label in (("ROOT_PASSWORD", "root"), ("PASSWORD", "app")):
        key = f"REPORTS_MONGO_{field}"
        value = preferred.get(key)
        if value is not None:
            if not valid_secret(value) or value in used:
                raise ValueError(f"credenciales MongoDB de reportes con secreto "
                                 f"{label} inválido o repetido; no se sobrescriben")
        else:
            while True:
                value = secrets.token_hex(16)
                if value not in used:
                    break
        secrets_by_field[field] = value
        used.add(value)
    return {
        "REPORTS_MONGO_ROOT_USER": REPORTS_MONGO_ROOT_USER,
        "REPORTS_MONGO_ROOT_PASSWORD": secrets_by_field["ROOT_PASSWORD"],
        "REPORTS_MONGO_USER": REPORTS_MONGO_USER,
        "REPORTS_MONGO_PASSWORD": secrets_by_field["PASSWORD"],
        "REPORTS_MONGO_DATABASE": REPORTS_MONGO_DATABASE,
        "REPORTS_MONGO_URL": mongo_url(REPORTS_MONGO_USER,
                                       secrets_by_field["PASSWORD"],
                                       REPORTS_MONGO_DATABASE),
    }


def render_credentials(values):
    return "".join(f"{key}={value}\n" for key, value in values.items())


def read_private_credentials(path, keys, label):
    if path.is_symlink() or not path.is_file() or stat.S_IMODE(path.stat().st_mode) != 0o600:
        raise ValueError(f"credenciales {label} no privadas; no se sobrescriben")
    try:
        pairs = [line.split("=", 1) for line in path.read_text().splitlines()]
    except (OSError, UnicodeError) as error:
        raise ValueError(f"no se pudieron leer las credenciales {label}") from error
    except ValueError as error:
        raise ValueError(f"credenciales {label} con formato inesperado") from error
    if any(len(pair) != 2 for pair in pairs):
        raise ValueError(f"credenciales {label} con formato inesperado; no se sobrescriben")
    values = dict(pairs)
    if len(values) != len(pairs) or set(values) != set(keys):
        raise ValueError(f"credenciales {label} incompletas o inesperadas; no se sobrescriben")
    return values


def require_account_credentials(path, prefix, users, label):
    keys = [f"{prefix}_{role}_{field}"
            for role in users for field in ("USER", "PASSWORD")]
    values = read_private_credentials(path, keys, label)
    passwords = []
    for role, user in users.items():
        role_prefix = f"{prefix}_{role}"
        if values[f"{role_prefix}_USER"] != user:
            raise ValueError(f"credenciales {label} con usuario inesperado; no se sobrescriben")
        password = values[f"{role_prefix}_PASSWORD"]
        if not re.fullmatch(r"[0-9a-f]{32}", password):
            raise ValueError(f"credenciales {label} con secreto inválido; no se sobrescriben")
        passwords.append(password)
    if len(set(passwords)) != len(passwords):
        raise ValueError(f"credenciales {label} con secretos repetidos; no se sobrescriben")
    return values


def read_values(path, label):
    if path.is_symlink() or not path.is_file() or stat.S_IMODE(path.stat().st_mode) != 0o600:
        raise ValueError(f"credenciales {label} no privadas; no se sobrescriben")
    try:
        text = path.read_text()
        pairs = [line.split("=", 1) for line in text.splitlines()]
    except (OSError, UnicodeError) as error:
        raise ValueError(f"no se pudieron leer las credenciales {label}") from error
    if any(len(pair) != 2 for pair in pairs):
        raise ValueError(f"credenciales {label} con formato inesperado; no se sobrescriben")
    values = dict(pairs)
    if len(values) != len(pairs):
        raise ValueError(f"credenciales {label} con claves repetidas; no se sobrescriben")
    return text, values


def operation_extension(path, preferred):
    if not (path.exists() or path.is_symlink()):
        values = operation_credentials(preferred)
        return values, render_credentials(values)
    text, values = read_values(path, "de operación")
    validate_account_values(values, OPERATION_PREFIX, OPERATION_USERS,
                            "de operación", ("PUBLISHER", "CONSUMER"))
    completed = complete_account_credentials(values, OPERATION_PREFIX, OPERATION_USERS,
                                             preferred, "de operación")
    additions = {key: value for key, value in completed.items() if key not in values}
    return completed, (text + render_credentials(additions) if additions else None)


def inspect_services(path):
    if not (path.exists() or path.is_symlink()):
        return None, None, {}
    text, values = read_values(path, "de integración")
    fields = ("URL", "USER", "PASSWORD", "TLS_CA")
    allowed = {f"{prefix}_RABBITMQ_{field}"
               for prefix in INTEGRATION_PREFIXES for field in fields}
    allowed |= REPORTS_MONGO_KEYS
    if not set(values) <= allowed:
        raise ValueError("credenciales de integración inesperadas; no se sobrescriben")
    required = {f"{prefix}_RABBITMQ_{field}"
                for prefix in ("IDENTITY", "OPERATION", "REALTIME") for field in fields}
    if not required <= set(values):
        raise ValueError("credenciales de integración incompletas; no se sobrescriben")
    for prefix, url, user in (("IDENTITY", P2B_URL, P2B_USERS["WORKER"]),
                              ("OPERATION", OPERATION_URL, OPERATION_USERS["PUBLISHER"]),
                              ("REALTIME", P2B_URL, P2B_USERS["CLIENT"])):
        if (values[f"{prefix}_RABBITMQ_URL"] != url
                or values[f"{prefix}_RABBITMQ_USER"] != user
                or values[f"{prefix}_RABBITMQ_TLS_CA"] != RABBITMQ_CA
                or not valid_secret(values[f"{prefix}_RABBITMQ_PASSWORD"])):
            raise ValueError("credenciales de integración inesperadas; no se sobrescriben")
    old_secrets = [values[f"{prefix}_RABBITMQ_PASSWORD"]
                   for prefix in ("IDENTITY", "OPERATION", "REALTIME")]
    if len(set(old_secrets)) != len(old_secrets):
        raise ValueError("credenciales de integración con secretos repetidos; no se sobrescriben")
    preferred = {"PUBLISHER": values["OPERATION_RABBITMQ_PASSWORD"]}
    for role, prefix, user, ca in (
            ("SERVICE", "OPERATION_PERMISSIONS", OPERATION_USERS["SERVICE"], RABBITMQ_CA),
            ("REALTIME", "REALTIME_OPERATION", OPERATION_USERS["REALTIME"], RABBITMQ_CA),
            ("CATALOG_PUBLISHER", "CATALOG", OPERATION_USERS["CATALOG_PUBLISHER"], CATALOG_CA),
            ("CATALOG_CONSUMER", "OPERATION_CATALOG", OPERATION_USERS["CATALOG_CONSUMER"],
             RABBITMQ_CA),
            ("REPORTS_CONSUMER", "REPORTS", OPERATION_USERS["REPORTS_CONSUMER"],
             RABBITMQ_CA)):
        keys = {f"{prefix}_RABBITMQ_{field}" for field in fields}
        present = keys & set(values)
        if present and present != keys:
            raise ValueError("credenciales de integración incompletas; no se sobrescriben")
        if not present:
            continue
        if (values[f"{prefix}_RABBITMQ_URL"] != OPERATION_URL
                or values[f"{prefix}_RABBITMQ_USER"] != user
                or values[f"{prefix}_RABBITMQ_TLS_CA"] != ca
                or not valid_secret(values[f"{prefix}_RABBITMQ_PASSWORD"])):
            raise ValueError("credenciales de integración inesperadas; no se sobrescriben")
        preferred[role] = values[f"{prefix}_RABBITMQ_PASSWORD"]
    mongo_present = REPORTS_MONGO_KEYS & set(values)
    if mongo_present and mongo_present != REPORTS_MONGO_KEYS:
        raise ValueError("credenciales MongoDB de reportes incompletas; no se sobrescriben")
    if mongo_present:
        if (values["REPORTS_MONGO_ROOT_USER"] != REPORTS_MONGO_ROOT_USER
                or values["REPORTS_MONGO_USER"] != REPORTS_MONGO_USER
                or values["REPORTS_MONGO_DATABASE"] != REPORTS_MONGO_DATABASE):
            raise ValueError("credenciales MongoDB de reportes inesperadas; no se sobrescriben")
        for field in ("ROOT_PASSWORD", "PASSWORD"):
            if not valid_secret(values[f"REPORTS_MONGO_{field}"]):
                raise ValueError("credenciales MongoDB de reportes con secreto inválido; "
                                 "no se sobrescriben")
        if values["REPORTS_MONGO_ROOT_PASSWORD"] == values["REPORTS_MONGO_PASSWORD"]:
            raise ValueError("credenciales MongoDB de reportes con secretos repetidos; "
                             "no se sobrescriben")
        expected_url = mongo_url(REPORTS_MONGO_USER,
                                 values["REPORTS_MONGO_PASSWORD"],
                                 REPORTS_MONGO_DATABASE)
        if values["REPORTS_MONGO_URL"] != expected_url:
            raise ValueError("credenciales MongoDB de reportes inesperadas; no se sobrescriben")
        preferred["REPORTS_MONGO_ROOT_PASSWORD"] = values["REPORTS_MONGO_ROOT_PASSWORD"]
        preferred["REPORTS_MONGO_PASSWORD"] = values["REPORTS_MONGO_PASSWORD"]
    return text, values, preferred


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


def extend_integration_credentials(output):
    folder = output / "rabbitmq"
    if folder.exists() or folder.is_symlink():
        if (folder.is_symlink() or not folder.is_dir()
                or stat.S_IMODE(folder.stat().st_mode) != 0o700):
            raise ValueError("directorio de credenciales del broker no privado; no se sobrescribe")
    else:
        private_directory(folder)
    p2b_path = folder / "p2b.env"
    operation_path = folder / "operation.env"
    services_path = folder / "services.env"
    p2b_exists = p2b_path.exists() or p2b_path.is_symlink()
    p2b = (require_account_credentials(p2b_path, "PROMETEO_P2B", P2B_USERS, "P2b")
           if p2b_exists else p2b_credentials())
    services_text, services, preferred = inspect_services(services_path)
    if services is not None and not p2b_exists:
        p2b["PROMETEO_P2B_WORKER_PASSWORD"] = services["IDENTITY_RABBITMQ_PASSWORD"]
        p2b["PROMETEO_P2B_CLIENT_PASSWORD"] = services["REALTIME_RABBITMQ_PASSWORD"]
    operation, operation_text = operation_extension(operation_path, preferred)
    mongo = reports_mongo_credentials(preferred)
    expected = integration_credentials(p2b, operation, mongo)
    if services is not None:
        mismatches = [key for key, value in services.items() if expected.get(key) != value]
        if mismatches:
            raise ValueError("credenciales de integración no coinciden con las de provisión; "
                             "no se sobrescriben")
        additions = {key: value for key, value in expected.items()
                     if key not in services}
        if additions:
            write_private(services_path, services_text + render_credentials(additions))
    else:
        write_private(services_path, render_credentials(expected))
    if operation_text is not None:
        write_private(operation_path, operation_text)
    if not p2b_exists:
        write_private(p2b_path, render_credentials(p2b))


def expected_files():
    files = ["dev.env", "manifest.json", "ca/private.key", "ca/ca.crt",
             "jwt/private.pem", "nginx/cors_origins.conf",
             "rabbitmq/p2b.env", "rabbitmq/operation.env", "rabbitmq/services.env"]
    for service in ("gateway", "identity", "postgres", "operation", "realtime",
                    "reports"):
        files.extend(f"tls/{service}/{name}" for name in
                     (f"{service}.crt", f"{service}.key", "ca.crt"))
    return files


def additive_files():
    """Extended material may be absent in a directory prepared earlier."""
    return ([f"tls/operation/{name}" for name in
             ("operation.crt", "operation.key", "ca.crt")]
            + [f"tls/realtime/{name}" for name in
               ("realtime.crt", "realtime.key", "ca.crt")]
            + [f"tls/reports/{name}" for name in
               ("reports.crt", "reports.key", "ca.crt")]
            + ["rabbitmq/p2b.env", "rabbitmq/operation.env", "rabbitmq/services.env"])


UPGRADABLE_KEYS = {
    "hosts", "port", "realtime_port", "cors_origins", "runtime_uid",
    "runtime_gid", "public_api_origin", "public_realtime_origin",
    "realtime_bind", "version",
}


def in_place_upgradable(existing, config):
    """Hosts/ports/CORS change the public surface only; secrets stay intact."""
    return all(existing.get(key) == config.get(key)
               for key in set(existing) | set(config) if key not in UPGRADABLE_KEYS)


def update_cors(output, config):
    path = output / "nginx" / "cors_origins.conf"
    cors = "".join(f'"{value}" "{value}";\n' for value in config["cors_origins"])
    if path.read_text() != cors:
        write_private(path, cors)


def can_reuse(output, config, overwrite):
    entries = [path for path in output.iterdir() if path.name != ".prepare.lock"]
    if not entries:
        return None
    manifest = output / "manifest.json"
    if not manifest.is_file():
        raise ValueError("directorio no reconocido: no se modifica; use otro --output-dir")
    existing = manifest_config(json.loads(manifest.read_text()))
    if overwrite:
        return None
    if not in_place_upgradable(existing, config):
        raise ValueError("configuración distinta; no se aplica en sitio "
                         "(rotación explícita: --overwrite)")
    missing = [name for name in expected_files() if not (output / name).is_file()]
    if any(name not in additive_files() for name in missing):
        raise ValueError("material incompleto; no se repara ni rota sin --overwrite")
    for name in expected_files():
        path = output / name
        if not path.exists():
            continue  # Additive material is created by extend_* below.
        if path.is_symlink() or stat.S_IMODE(path.stat().st_mode) != 0o600:
            raise ValueError("material existente no privado; revisar permisos/enlaces manualmente")
    return existing


def ensure_public_certificates(output, config):
    """Reissue only gateway/realtime material that lacks the requested hosts."""
    hosts = config["hosts"]
    expected = {
        "gateway": [*hosts, "localhost", "127.0.0.1", "::1"],
        "realtime": ["realtime", "localhost", *hosts],
    }
    reissued = []
    for service, names in expected.items():
        names = list(dict.fromkeys(names))
        if not certificate_covers(output, service, names):
            reissue_service(output, service, names)
            reissued.append(service)
    return reissued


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
        existing = can_reuse(output, config, args.overwrite)
        if existing is not None:
            extend_catalog_material(output)
            extend_operation_material(output)
            extend_realtime_material(output, config["hosts"])
            add_service_material(output, "reports", ["reports"])
            extend_rabbitmq_material(output)
            extend_rabbitmq_credentials(output)
            extend_integration_credentials(output)
            reissued = ensure_public_certificates(output, config)
            update_cors(output, config)
            update_environment(output, config)
            manifest = json.dumps(config, indent=2) + "\n"
            if (output / "manifest.json").read_text() != manifest:
                write_private(output / "manifest.json", manifest)
            note = ("; certificados reemitidos: " + ", ".join(reissued)
                    + " (reinicie gateway/realtime)") if reissued else ""
            print(f"Material existente conservado: {output / 'dev.env'}{note}")
            return
        with tempfile.TemporaryDirectory(prefix=".prepare-", dir=output) as temporary:
            staging = Path(temporary)
            generate_material(staging, config["hosts"])
            add_service_material(staging, "reports", ["reports"])
            private_directory(staging / "nginx")
            private_directory(staging / "rabbitmq")
            cors = "".join(f'"{value}" "{value}";\n' for value in config["cors_origins"])
            write_private(staging / "nginx/cors_origins.conf", cors)
            write_private(staging / "rabbitmq/credentials.env", rabbitmq_credentials())
            p2b = p2b_credentials()
            operation = operation_credentials()
            write_private(staging / "rabbitmq/p2b.env", render_credentials(p2b))
            write_private(staging / "rabbitmq/operation.env",
                          render_credentials(operation))
            write_private(staging / "rabbitmq/services.env",
                          render_credentials(integration_credentials(
                              p2b, operation, reports_mongo_credentials())))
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
