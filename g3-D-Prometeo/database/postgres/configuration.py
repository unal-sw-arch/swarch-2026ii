"""Validate infrastructure credentials before opening a database connection."""
from dataclasses import dataclass, field
from pathlib import Path
import re

DOMAINS = ("identity", "catalog", "operation")


class ConfigurationError(ValueError):
    pass


@dataclass(frozen=True)
class DatabaseRole:
    domain: str
    username: str
    password: str = field(repr=False)

    @property
    def database(self):
        return f"prometeo_{self.domain}"


def read_password(environment, prefix):
    value = environment.get(prefix)
    filename = environment.get(f"{prefix}_FILE")
    if (value is not None) == (filename is not None):
        raise ConfigurationError(f"Configure exactamente {prefix} o {prefix}_FILE")
    if filename is not None:
        try:
            value = Path(filename).read_text(encoding="utf-8").removesuffix("\n")
        except (OSError, UnicodeError):
            raise ConfigurationError(f"No se pudo leer {prefix}_FILE") from None
    if not value or "\0" in value:
        raise ConfigurationError(f"{prefix} no puede estar vacío ni contener NUL")
    return value


def load_role(environment, domain):
    prefix = f"PROMETEO_{domain.upper()}_DB"
    username = environment.get(f"{prefix}_USER", "")
    if (
        not re.fullmatch(r"[a-z_][a-z0-9_]{0,62}", username)
        or username == "postgres"
        or username.startswith("pg_")
    ):
        raise ConfigurationError(f"{prefix}_USER debe ser un rol dedicado válido")
    return DatabaseRole(domain, username, read_password(environment, f"{prefix}_PASSWORD"))


def load_roles(environment):
    roles = tuple(load_role(environment, domain) for domain in DOMAINS)
    if len({role.username for role in roles}) != len(roles):
        raise ConfigurationError("Cada dominio requiere un usuario diferente")
    if len({role.password for role in roles}) != len(roles):
        raise ConfigurationError("Cada dominio requiere una contraseña diferente")
    return roles


def role_environment(environment, roles):
    result = dict(environment)
    for role in roles:
        prefix = f"PROMETEO_{role.domain.upper()}_DB"
        result[f"{prefix}_USER"] = role.username
        result[f"{prefix}_PASSWORD"] = role.password
    return result


def require_development(environment, enabled):
    if not enabled or environment.get("PROMETEO_ENV") != "development":
        raise ConfigurationError(
            "Semillas bloqueadas: requieren PROMETEO_ENV=development y "
            "--enable-development-fixtures"
        )
