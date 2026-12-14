"""Enforce TLS before delegating to the unmodified official PostgreSQL entrypoint."""
import os
from pathlib import Path
import pwd
import sys

from configuration import ConfigurationError, load_roles, read_password, require_development
from prepare_tls import TlsError, prepare_tls

OFFICIAL_ENTRYPOINT = "/usr/local/bin/docker-entrypoint.sh"


def validate_startup(environment):
    roles = load_roles(environment)
    administrator_password = read_password(environment, "POSTGRES_PASSWORD")
    if administrator_password in {role.password for role in roles}:
        raise ConfigurationError("El administrador requiere una contraseña separada")
    if environment.get("POSTGRES_USER", "postgres") != "postgres":
        raise ConfigurationError("POSTGRES_USER debe ser postgres")
    if environment.get("POSTGRES_DB", "postgres") != "postgres":
        raise ConfigurationError("POSTGRES_DB debe ser postgres")
    if environment.get("POSTGRES_HOST_AUTH_METHOD", "scram-sha-256") != "scram-sha-256":
        raise ConfigurationError("Solo se admite POSTGRES_HOST_AUTH_METHOD=scram-sha-256")
    enabled = environment.get("PROMETEO_ENABLE_DEVELOPMENT_FIXTURES", "0")
    if enabled not in ("0", "1"):
        raise ConfigurationError("PROMETEO_ENABLE_DEVELOPMENT_FIXTURES debe ser 0 o 1")
    if enabled == "1":
        require_development(environment, enabled=True)
    directory = Path(environment.get("PGDATA", "/var/lib/postgresql/data"))
    if (directory / "PG_VERSION").exists() and not (directory / ".prometeo_initialized").is_file():
        raise ConfigurationError(
            "Volumen previo o inicialización interrumpida: falta .prometeo_initialized; "
            "requiere revisión, no se borra ni arranca automáticamente"
        )


def postgres_command(arguments):
    return [
        OFFICIAL_ENTRYPOINT, *arguments,
        "-c", "ssl=on",
        "-c", "ssl_cert_file=/run/postgres_tls/postgres.crt",
        "-c", "ssl_key_file=/run/postgres_tls/postgres.key",
        "-c", "ssl_ca_file=/run/postgres_tls/ca.crt",
        "-c", "hba_file=/etc/prometeo/pg_hba.conf",
        "-c", "password_encryption=scram-sha-256",
    ]


def main(arguments):
    arguments = arguments or ["postgres"]
    if arguments[0].startswith("-"):
        arguments = ["postgres", *arguments]
    help_requested = any(value in ("--help", "--version", "-V", "-?", "--describe-config")
                         for value in arguments[1:])
    if arguments[0] != "postgres" or help_requested:
        os.execv(OFFICIAL_ENTRYPOINT, [OFFICIAL_ENTRYPOINT, *arguments])
    validate_startup(os.environ)
    if os.geteuid() != 0:
        raise ConfigurationError("El wrapper requiere inicio como root; PostgreSQL baja a postgres")
    owner = pwd.getpwnam("postgres")
    prepare_tls("/run/tls_source", "/run/postgres_tls", owner.pw_uid, owner.pw_gid)
    command = postgres_command(arguments)
    os.execv(OFFICIAL_ENTRYPOINT, command)


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except (ConfigurationError, TlsError) as error:
        print(error, file=sys.stderr)
        sys.exit(1)
