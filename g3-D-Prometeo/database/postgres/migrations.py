"""Apply ordered domain migrations transactionally, checking immutable checksums."""
import hashlib
from pathlib import Path
import re

from psql_runner import run_sql

ROOT = Path(__file__).resolve().parent
APPROVED_DOMAINS = ("identity", "catalog", "operation")


def migration_files(directory):
    paths = sorted(directory.glob("*.sql"))
    versions = []
    for path in paths:
        match = re.fullmatch(r"([0-9]{4})_[a-z0-9_]+\.sql", path.name)
        if not match:
            raise ValueError("Nombre de migración inválido")
        versions.append(int(match[1]))
    if not paths or versions != list(range(1, len(paths) + 1)):
        raise ValueError("Las migraciones deben ser consecutivas y sin versiones duplicadas")
    return paths


def migration_checksum(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def migrate_domain(environment, domain):
    if domain not in APPROVED_DOMAINS:
        raise ValueError("Dominio sin migraciones aprobadas")
    template = (ROOT / "sql/migration_transaction.sql").read_text(encoding="utf-8")
    for path in migration_files(ROOT / "migrations" / domain):
        connection = dict(
            environment, PROMETEO_MIGRATION_DOMAIN=domain,
            PROMETEO_MIGRATION_VERSION=path.name[:4],
            PROMETEO_MIGRATION_CHECKSUM=migration_checksum(path),
        )
        contents = template.replace("-- MIGRATION_BODY", path.read_text(encoding="utf-8"))
        run_sql(path, f"prometeo_{domain}", connection, contents=contents)


def migrate_identity(environment):
    migrate_domain(environment, "identity")


def migrate_catalog(environment):
    migrate_domain(environment, "catalog")


def migrate_operation(environment):
    migrate_domain(environment, "operation")
