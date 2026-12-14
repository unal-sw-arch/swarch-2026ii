"""Deliberately insecure fixtures: development only, with two explicit gates."""
import argparse
import os
from pathlib import Path
import sys

from configuration import ConfigurationError, load_role, require_development
from passwords import hash_password, verify_password
from psql_runner import PsqlError, run_sql


def development_fixtures():
    fixtures = []
    for username, role, password in (
        ("admin", "admin", "admin"),
        ("daguilastro", "waiter", "1234567890@Bc"),
    ):
        encoded = hash_password(password)
        if not verify_password(password, encoded):
            raise RuntimeError("No se pudo verificar un fixture de desarrollo")
        fixtures.append({
            "name": username, "username": username, "role": role, "password_hash": encoded,
        })
    return fixtures


def seed(environment, enabled=False):
    require_development(environment, enabled)
    identity = load_role(environment, "identity")
    catalog = load_role(environment, "catalog")
    connection = dict(
        environment, PGUSER=identity.username, PGPASSWORD=identity.password,
        PROMETEO_ENABLE_DEVELOPMENT_FIXTURES="1",
    )
    connection.pop("PGPASSFILE", None)
    for index, fixture in enumerate(development_fixtures()):
        for key, value in fixture.items():
            connection[f"PROMETEO_FIXTURE_{index}_{key.upper()}"] = value
    script = Path(__file__).resolve().parent / "seeds/development.sql"
    run_sql(script, identity.database, connection)
    catalog_connection = dict(
        environment, PGUSER=catalog.username, PGPASSWORD=catalog.password,
        PROMETEO_ENABLE_DEVELOPMENT_FIXTURES="1",
    )
    catalog_connection.pop("PGPASSFILE", None)
    run_sql(script.with_name("catalog_development.sql"), catalog.database, catalog_connection)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--enable-development-fixtures", action="store_true")
    arguments = parser.parse_args()
    try:
        seed(os.environ, enabled=arguments.enable_development_fixtures)
    except (ConfigurationError, PsqlError, RuntimeError) as error:
        print(error, file=sys.stderr)
        sys.exit(1)
    print("Semillas de desarrollo aplicadas sin modificar usuarios existentes.")
