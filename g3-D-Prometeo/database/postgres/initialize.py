"""Provision a new dedicated cluster's three domain databases and migration 0001."""
import argparse
import os
from pathlib import Path
import sys

from configuration import ConfigurationError, load_roles, role_environment
from migrations import APPROVED_DOMAINS, migrate_domain
from psql_runner import PsqlError, run_sql

ROOT = Path(__file__).resolve().parent


def initialize(environment):
    roles = load_roles(environment)
    administrator = environment.get("PGUSER")
    if not administrator or administrator in {role.username for role in roles}:
        raise ConfigurationError("PGUSER debe identificar un administrador separado")
    connection = role_environment(environment, roles)
    run_sql(ROOT / "sql/bootstrap.sql", "postgres", connection)
    for role in roles:
        scoped = dict(connection, PROMETEO_DOMAIN_DB_USER=role.username)
        run_sql(ROOT / "sql/domain_permissions.sql", role.database, scoped)
        if role.domain in APPROVED_DOMAINS:
            migrate_domain(scoped, role.domain)


if __name__ == "__main__":
    argparse.ArgumentParser(description=__doc__).parse_args()
    try:
        initialize(os.environ)
    except (ConfigurationError, PsqlError) as error:
        print(error, file=sys.stderr)
        sys.exit(1)
    print("Inicialización PostgreSQL completada; semillas no aplicadas.")
