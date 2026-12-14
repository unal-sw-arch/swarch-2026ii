"""Respaldo, verificación y restauración de las bases del Lab 5 (rol P3).

Trabaja dentro del contenedor ``postgres`` del proyecto Compose (``docker exec``
como usuario ``postgres`` por el socket local), así que no necesita puertos
publicados ni contraseñas. Los respaldos quedan en
``<stack>/.local/lab05/backups/<fecha>-<etiqueta>/``, fuera de Git.

Subcomandos:

``backup``
    ``pg_dump -Fc --create`` de cada base y un ``manifest.json`` con el SHA-256
    del archivo y el número de filas de cada tabla. Después ejecuta ``verify``.

``verify DIRECTORIO``
    Restaura cada respaldo en una base temporal (``<base>_lab05_check``),
    compara las filas por tabla con el manifiesto y borra la base temporal. No
    toca las bases en uso.

``restore DIRECTORIO --yes``
    Detiene los servicios que usan las bases elegidas (por defecto solo
    ``operation``, como pide la sección 7.5), borra cada base
    (``DROP DATABASE ... WITH (FORCE)``) y la recrea con ``pg_restore --create``
    (conserva propiedades, ACL y permisos),
    comprueba las filas, vuelve a arrancar los servicios, reinicia el gateway
    (en la línea base resuelve ``operation`` solo al arrancar) y espera a que
    los ``/health`` respondan 200.

Ejemplos:

    python3 -B laboratory_05/environment/db_snapshot.py backup --label datos-lab05
    python3 -B laboratory_05/environment/db_snapshot.py verify .local/lab05/backups/<dir>
    python3 -B laboratory_05/environment/db_snapshot.py restore .local/lab05/backups/<dir> \
        --yes --connect 127.0.0.1
"""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
import time

sys.path.insert(0, str(Path(__file__).resolve().parent))
from lab05_common import (  # noqa: E402
    Lab05Error, Origin, Stack, add_stack_arguments, compose_containers, ensure_private_dir,
    run, single_container, write_private_text,
)

DATABASES = {
    "identity": "prometeo_identity",
    "catalog": "prometeo_catalog",
    "operation": "prometeo_operation",
}
HEALTH_PATHS = {
    "identity": "/api/v1/identity/health",
    "catalog": "/api/v1/catalog/health",
    "operation": "/api/v1/operation/health",
}
CHECK_SUFFIX = "_lab05_check"
ROW_COUNT_SQL = (
    "SELECT table_name, (xpath('/row/c/text()', query_to_xml(format("
    "'SELECT count(*) AS c FROM %I.%I', table_schema, table_name), false, true, '')))[1]::text "
    "FROM information_schema.tables WHERE table_schema = 'public' "
    "AND table_type = 'BASE TABLE' ORDER BY table_name"
)
LABEL_PATTERN = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_.-]{0,40}$")


def log(message):
    print(f"[db] {message}", flush=True)


def parse_databases(value: str) -> list[str]:
    names = [item.strip() for item in value.split(",") if item.strip()]
    if names == ["all"]:
        return list(DATABASES)
    unknown = [name for name in names if name not in DATABASES]
    if not names or unknown:
        raise argparse.ArgumentTypeError(
            f"bases válidas: {', '.join(DATABASES)} o all (recibido {value!r})")
    return list(dict.fromkeys(names))


def parse_row_counts(output: str) -> dict[str, int]:
    counts = {}
    for line in output.splitlines():
        if not line.strip():
            continue
        table, _, count = line.partition("|")
        counts[table] = int(count)
    return counts


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


class Postgres:
    """Ejecuta herramientas de PostgreSQL dentro del contenedor del stack."""

    def __init__(self, container: str):
        self.container = container

    def command(self, *arguments, interactive=False):
        command = ["docker", "exec"]
        if interactive:
            command.append("-i")
        command += ["--user", "postgres", "-e", "PGHOST=/var/run/postgresql",
                    "-e", "PGUSER=postgres", self.container, *arguments]
        return command

    def sql(self, database: str, statement: str) -> str:
        output = run(self.command("psql", "-X", "-v", "ON_ERROR_STOP=1", "-A", "-t", "-F", "|",
                                  "-d", database, "-c", statement)).stdout
        return output.decode("utf-8")

    def row_counts(self, database: str) -> dict[str, int]:
        return parse_row_counts(self.sql(database, ROW_COUNT_SQL))

    def dump(self, database: str, target: Path) -> None:
        with target.open("wb") as handle:
            run(self.command("pg_dump", "-Fc", "--create", "-d", database), stdout=handle)

    def restore(self, source: Path, *arguments) -> None:
        with source.open("rb") as handle:
            result = subprocess.run(self.command("pg_restore", "--exit-on-error", *arguments,
                                                 interactive=True),
                                    stdin=handle, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                    check=False)
        if result.returncode != 0:
            raise Lab05Error("pg_restore falló: "
                             + result.stderr.decode("utf-8", "replace").strip()[-800:])

    def drop(self, database: str) -> None:
        self.sql("postgres", f'DROP DATABASE IF EXISTS "{database}" WITH (FORCE)')


# --------------------------------------------------------------------------
# Subcomandos
# --------------------------------------------------------------------------

def backup(stack: Stack, postgres: Postgres, databases: list[str], label: str) -> Path:
    stamp = time.strftime("%Y%m%d-%H%M%S")
    directory = ensure_private_dir(stack.private_dir / "backups" / f"{stamp}-{label}")
    manifest = {"project": stack.project, "createdAt": time.strftime("%Y-%m-%dT%H:%M:%S%z"),
                "label": label, "databases": {}}
    for name in databases:
        database = DATABASES[name]
        target = directory / f"{database}.dump"
        before = postgres.row_counts(database)
        postgres.dump(database, target)
        after = postgres.row_counts(database)
        if before != after:
            raise Lab05Error(f"{database} cambió mientras se respaldaba. Detenga la carga "
                             "(JMeter, scripts de humo, clientes) y repita")
        target.chmod(0o600)
        manifest["databases"][name] = {
            "database": database, "file": target.name, "bytes": target.stat().st_size,
            "sha256": sha256_file(target), "rowCounts": after,
        }
        log(f"{database}: {target.stat().st_size} bytes, {sum(after.values())} filas "
            f"en {len(after)} tablas")
    write_private_text(directory / "manifest.json", json.dumps(manifest, indent=2) + "\n")
    log(f"respaldo en {directory}")
    return directory


def load_manifest(directory: Path, stack: Stack) -> dict:
    path = Path(directory) / "manifest.json"
    if not path.is_file():
        raise Lab05Error(f"no existe {path}")
    manifest = json.loads(path.read_text(encoding="utf-8"))
    if manifest.get("project") != stack.project:
        raise Lab05Error(f"el respaldo es del proyecto {manifest.get('project')!r} y el stack es "
                         f"{stack.project!r}")
    return manifest


def checked_file(directory: Path, entry: dict) -> Path:
    path = Path(directory) / entry["file"]
    if not path.is_file():
        raise Lab05Error(f"falta {path}")
    if sha256_file(path) != entry["sha256"]:
        raise Lab05Error(f"{path} no coincide con el SHA-256 del manifiesto")
    return path


def compare_counts(database: str, expected: dict, actual: dict) -> None:
    if expected != actual:
        differences = sorted(
            f"{table}: esperado {expected.get(table)} y hay {actual.get(table)}"
            for table in set(expected) | set(actual) if expected.get(table) != actual.get(table))
        raise Lab05Error(f"{database} no coincide con el manifiesto: " + "; ".join(differences))


def verify(stack: Stack, postgres: Postgres, directory: Path, databases=None) -> None:
    manifest = load_manifest(directory, stack)
    for name, entry in manifest["databases"].items():
        if databases and name not in databases:
            continue
        source = checked_file(directory, entry)
        scratch = entry["database"] + CHECK_SUFFIX
        postgres.drop(scratch)
        postgres.sql("postgres", f'CREATE DATABASE "{scratch}" OWNER postgres')
        try:
            postgres.sql("postgres", f'REVOKE ALL ON DATABASE "{scratch}" FROM PUBLIC')
            postgres.restore(source, "-d", scratch)
            compare_counts(entry["database"], entry["rowCounts"], postgres.row_counts(scratch))
        finally:
            postgres.drop(scratch)
        log(f"{entry['database']}: restauración de prueba correcta "
            f"({sum(entry['rowCounts'].values())} filas)")


def stop_services(project: str, services: list[str]) -> list[str]:
    stopped = []
    for service in services:
        ids = [item["id"] for item in compose_containers(project, service)
               if item["state"] == "running"]
        if ids:
            run(["docker", "stop", *ids])
            stopped += ids
            log(f"detenido {service} ({len(ids)} contenedor(es))")
    return stopped


def wait_healthy(origin: Origin, services: list[str], timeout: int) -> None:
    deadline = time.monotonic() + timeout
    pending = list(services)
    while pending:
        for service in list(pending):
            try:
                status = origin.request("GET", HEALTH_PATHS[service])[0]
            except OSError:
                status = None
            if status == 200:
                pending.remove(service)
        if not pending:
            break
        if time.monotonic() >= deadline:
            raise Lab05Error(f"{pending} no respondió /health 200 en {timeout} s")
        time.sleep(2)


def restore(stack: Stack, postgres: Postgres, directory: Path, databases: list[str],
            origin: Origin | None, timeout: int) -> None:
    manifest = load_manifest(directory, stack)
    missing = [name for name in databases if name not in manifest["databases"]]
    if missing:
        raise Lab05Error(f"el respaldo no incluye {missing}")
    sources = {name: checked_file(directory, manifest["databases"][name]) for name in databases}

    stopped = stop_services(stack.project, databases)
    try:
        for name in databases:
            entry = manifest["databases"][name]
            # DROP ... WITH (FORCE) cierra cualquier conexión que quede; --create
            # recrea la base con sus propiedades, ACL y permisos del respaldo.
            postgres.drop(entry["database"])
            try:
                postgres.restore(sources[name], "--create", "-d", "postgres")
            except Lab05Error as error:
                raise Lab05Error(f"{error}. La base {entry['database']} puede haber quedado "
                                 "vacía: corrija la causa y repita restore") from error
            compare_counts(entry["database"], entry["rowCounts"],
                           postgres.row_counts(entry["database"]))
            log(f"{entry['database']} restaurada")
    finally:
        if stopped:
            run(["docker", "start", *stopped])
            log(f"arrancados {len(stopped)} contenedor(es)")
    gateways = [item["id"] for item in compose_containers(stack.project, "gateway")]
    if gateways:
        run(["docker", "restart", *gateways])
        log("gateway reiniciado")
    if origin is not None:
        wait_healthy(origin, databases, timeout)
        log("health 200 en " + ", ".join(databases))


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    add_stack_arguments(parser)
    commands = parser.add_subparsers(dest="command", required=True)

    backup_parser = commands.add_parser("backup", help="Respalda y verifica")
    backup_parser.add_argument("--databases", type=parse_databases, default=list(DATABASES),
                               help="identity,catalog,operation o all (por defecto all)")
    backup_parser.add_argument("--label", default="lab05")
    backup_parser.add_argument("--no-verify", action="store_true")

    verify_parser = commands.add_parser("verify", help="Restaura en bases temporales y compara")
    verify_parser.add_argument("directory", type=Path)

    restore_parser = commands.add_parser("restore", help="Reemplaza las bases por el respaldo")
    restore_parser.add_argument("directory", type=Path)
    restore_parser.add_argument("--databases", type=parse_databases, default=["operation"],
                                help="Por defecto solo operation (sección 7.5)")
    restore_parser.add_argument("--yes", action="store_true",
                                help="Confirma que se borran los datos actuales de esas bases")
    restore_parser.add_argument("--connect", help="Dirección para comprobar /health por el gateway")
    restore_parser.add_argument("--no-health-check", action="store_true")
    restore_parser.add_argument("--timeout", type=int, default=120)

    args = parser.parse_args(argv)
    stack = Stack(args.stack_dir, args.local_dir)
    postgres = Postgres(single_container(stack.project, "postgres"))

    if args.command == "backup":
        if not LABEL_PATTERN.match(args.label):
            raise Lab05Error("--label solo admite letras, números, '.', '_' y '-'")
        directory = backup(stack, postgres, args.databases, args.label)
        if not args.no_verify:
            verify(stack, postgres, directory)
    elif args.command == "verify":
        verify(stack, postgres, args.directory)
    else:
        if not args.yes:
            raise Lab05Error("restore borra los datos actuales de "
                             f"{', '.join(DATABASES[name] for name in args.databases)}; "
                             "repita con --yes")
        origin = None if args.no_health_check else Origin(stack.api_origin, stack.ca_file,
                                                          args.connect)
        restore(stack, postgres, args.directory, args.databases, origin, args.timeout)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Lab05Error as error:
        print(f"Error: {error}", file=sys.stderr)
        sys.exit(1)
