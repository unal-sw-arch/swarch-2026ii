"""New isolated acceptance stack; no compose, prepare_dev, installs or cleanup.

Run from project root: python -B services/catalog/tests/run_flutter_e2e.py
Requires existing Flutter dependencies and the local built identity/DB/catalog
images. Only the current gateway is rebuilt (no independent service suites).
Every resource and all Flutter writes belong to this new /tmp/opencode fixture.
"""
import base64
import importlib.util
import json
import os
from pathlib import Path
import secrets
import shutil
import socket
import ssl
import subprocess
import tempfile
import time
import urllib.request


ROOT = Path(__file__).resolve().parents[3]


def command(args, **kwargs):
    # Never echo commands: env files/defines can contain ephemeral credentials.
    result = subprocess.run(args, capture_output=True, text=True, **kwargs)
    if result.returncode:
        # Docker/Flutter output is expected not to contain credential values.
        raise RuntimeError(f"{args[0]} failed ({result.returncode}):\n{result.stdout}\n{result.stderr}")
    return result.stdout


def private(path, text):
    path.write_text(text)
    path.chmod(0o600)
    return path


def envfile(folder, name, values):
    return private(folder / name, "".join(f"{key}={value}\n" for key, value in values.items()))


def wait_for(check, label, limit=90):
    deadline = time.monotonic() + limit
    while time.monotonic() < deadline:
        try:
            if check():
                return
        except (OSError, RuntimeError):
            pass
        time.sleep(1)
    raise RuntimeError(f"Bounded readiness failed: {label}")


def temporary_flutter(folder):
    workspace = folder / "apps"
    for name in ("admin_client", "operational_client", "packages/device_auth"):
        source, destination = ROOT / "apps" / name, workspace / name
        # Copy the whole app shape, not a guessed subset of lib/metadata/assets.
        shutil.copytree(source, destination,
                        ignore=shutil.ignore_patterns("build", ".dart_tool", ".git", "ephemeral"))
    admin = workspace / "admin_client"
    (admin / ".dart_tool").mkdir()
    config = json.loads((ROOT / "apps/admin_client/.dart_tool/package_config.json").read_text())
    local = {"restaurante_admin": admin,
             "restaurante_app": workspace / "operational_client",
             "device_auth": workspace / "packages/device_auth"}
    # Preserve all existing SDK/cache resolutions, replace every local app root.
    for package in config["packages"]:
        original = package["rootUri"]
        if package["name"] in local:
            package["rootUri"] = local[package["name"]].as_uri()
        elif not original.startswith("file:"):
            resolved = (ROOT / "apps/admin_client/.dart_tool" / original).resolve()
            if ROOT / "apps" in resolved.parents:
                relative = resolved.relative_to(ROOT / "apps")
                package["rootUri"] = (workspace / relative).as_uri()
    private(admin / ".dart_tool/package_config.json", json.dumps(config))
    shutil.copy2(ROOT / "apps/admin_client/.dart_tool/package_graph.json",
                 admin / ".dart_tool/package_graph.json")
    (admin / "test").mkdir(exist_ok=True)
    shutil.copy2(ROOT / "services/catalog/tests/flutter_catalog_e2e_test.dart",
                 admin / "test/catalog_e2e_test.dart")
    return admin


def safe_logs(folder, names, forbidden):
    for name, container in names.items():
        result = subprocess.run(["docker", "logs", container], capture_output=True, text=True, check=True)
        log = result.stdout + result.stderr
        if any(secret and secret in log for secret in forbidden):
            raise RuntimeError(f"Sensitive material found in {name} logs (value suppressed)")
        private(folder / f"{name}.log", log)


def main():
    os.umask(0o077)
    folder = Path(tempfile.mkdtemp(prefix="catalog-flutter-e2e-", dir="/tmp/opencode"))
    suffix = secrets.token_hex(5)
    prefix = f"prometeo-e2e-{suffix}"
    api, database = f"{prefix}-api", f"{prefix}-dbnet"
    names = {name: f"{prefix}-{name}" for name in ("postgres", "identity", "catalog", "gateway")}
    volume = f"{prefix}-data"
    with socket.socket() as reservation:
        reservation.bind(("127.0.0.1", 0))
        port = reservation.getsockname()[1]
    origin = f"https://localhost:{port}"
    spec = importlib.util.spec_from_file_location("e2e_dev_tls", ROOT / "scripts/local/dev_tls.py")
    tls = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(tls)
    tls.generate_material(folder, ["localhost"])
    admin = temporary_flutter(folder)
    values = {"POSTGRES_USER": "postgres", "POSTGRES_DB": "postgres",
              "POSTGRES_PASSWORD": secrets.token_urlsafe(32),
              "PROMETEO_ENV": "development", "PROMETEO_ENABLE_DEVELOPMENT_FIXTURES": "1"}
    passwords = {}
    for domain in ("identity", "catalog", "operation"):
        passwords[domain] = secrets.token_urlsafe(32)
        values[f"PROMETEO_{domain.upper()}_DB_USER"] = f"e2e_{domain}"
        values[f"PROMETEO_{domain.upper()}_DB_PASSWORD"] = passwords[domain]
    postgres_env = envfile(folder, "postgres.env", values)
    # Docker suppresses host-published ports on an internal-only bridge.
    # API gets a fresh ordinary bridge; only gateway publishes loopback HTTPS.
    command(["docker", "network", "create", api])
    command(["docker", "network", "create", "--internal", database])
    command(["docker", "volume", "create", volume])
    command(["docker", "run", "-d", "--pull", "never", "--name", names["postgres"],
             "--network", database, "--network-alias", "postgres", "--env-file", str(postgres_env),
             "-v", f"{volume}:/var/lib/postgresql/data",
             "-v", f"{folder}/tls/postgres:/run/tls_source:ro",
             "-v", f"{ROOT}/database/postgres:/opt/prometeo/postgres:ro",
             "prometeologin-postgres:latest"])
    def database_ready():
        return command(["docker", "exec", "-u", "postgres", names["postgres"], "sh", "-c",
                        'test -f "$PGDATA/.prometeo_initialized" && pg_isready -q']).strip() == ""
    wait_for(database_ready, "new migrated/seeded PostgreSQL")
    for service in ("identity", "catalog"):
        upper = service.upper()
        config = {
            f"{upper}_DATABASE_URL": f"host=postgres dbname=prometeo_{service} user=e2e_{service} "
                f"password={passwords[service]} sslmode=verify-full sslrootcert=/run/tls/ca.crt",
            f"{upper}_TLS_CERT_FILE": f"/run/tls/{service}.crt",
            f"{upper}_TLS_KEY_FILE": f"/run/tls/{service}.key",
            "JWT_KEY_ID": "e2e-real-identity", "JWT_ISSUER": "prometeo-e2e",
            "PUBLIC_API_ORIGIN": origin, "DPOP_MAX_AGE_SECONDS": "300",
        }
        if service == "identity":
            config["JWT_PRIVATE_KEY_FILE"] = "/run/secrets/jwt.pem"
            key, image = "private.pem", "prometeologin-identity:latest"
        else:
            config["JWT_PUBLIC_KEY_FILE"] = "/run/secrets/jwt.pem"
            key, image = "public.pem", "prometeo-catalog-worker-runtime:ctx3cfbe85f845c"
        service_env = envfile(folder, f"{service}.env", config)
        command(["docker", "run", "-d", "--pull", "never", "--name", names[service],
                 "--user", f"{os.getuid()}:{os.getgid()}", "--network", database,
                 "--network-alias", service, "--env-file", str(service_env),
                 "-v", f"{folder}/tls/{service}:/run/tls:ro",
                 "-v", f"{folder}/jwt/{key}:/run/secrets/jwt.pem:ro", image])
        command(["docker", "network", "connect", "--alias", service, api, names[service]])
    gateway_image = f"{prefix}-gateway:acceptance"
    command(["docker", "build", "--target", "runtime", "-t", gateway_image, str(ROOT / "api_gateway")])
    private(folder / "cors.conf", "")
    command(["docker", "run", "-d", "--name", names["gateway"], "--network", api,
             "-e", f"PUBLIC_API_AUTHORITY=localhost:{port}",
             "-p", f"127.0.0.1:{port}:443",
             "-v", f"{folder}/tls/gateway:/run/tls:ro",
             "-v", f"{folder}/cors.conf:/etc/nginx/cors/origins.conf:ro", gateway_image])
    context = ssl.create_default_context(cafile=str(folder / "ca/ca.crt"))
    def healthy():
        with urllib.request.urlopen(origin + "/api/v1/catalog/health", context=context, timeout=3) as response:
            return response.status == 200
    private(folder / "manifest.json", json.dumps({"folder": str(folder), "origin": origin,
        "containers": names, "networks": [api, database], "volume": volume}, indent=2))
    print(f"Fixture: {folder}; isolated gateway: {origin}", flush=True)
    wait_for(healthy, "verified gateway -> catalog health")
    definitions = {
        "RESTAURANT_API_URL": origin,
        "PROMETEO_CA_CERT_BASE64": base64.b64encode((folder / "ca/ca.crt").read_bytes()).decode(),
        "E2E_FIXTURE_DIR": str(folder),
    }
    def flutter(phase):
        defines = private(folder / "defines.json", json.dumps({**definitions, "E2E_PHASE": phase}))
        output = command(["flutter", "test", "--no-pub", "--reporter", "expanded",
                          f"--dart-define-from-file={defines}", "test/catalog_e2e_test.dart"],
                         cwd=admin, timeout=220)
        private(folder / f"flutter-{phase}.log", output)
        print(output, end="")
    flutter("initial")
    (folder / "session.json").chmod(0o600)
    migration_sql = "SELECT version,checksum,applied_at FROM prometeo_migrations.versions ORDER BY version"
    def versions():
        return command(["docker", "exec", "-u", "postgres", names["postgres"],
                        "psql", "-d", "prometeo_catalog", "-Atc", migration_sql])
    before = versions()
    command(["docker", "restart", "--time", "10", names["postgres"]])
    wait_for(database_ready, "same PostgreSQL volume after restart")
    command(["docker", "restart", "--time", "10", names["catalog"]])
    wait_for(healthy, "catalog after restart")
    if before != versions():
        raise RuntimeError("Migration metadata changed across restart")
    flutter("restored")
    session = json.loads((folder / "session.json").read_text())
    safe_logs(folder, names, [*passwords.values(), values["POSTGRES_PASSWORD"],
        session["token"], session["replay"], "-----BEGIN PRIVATE KEY-----"])
    private(folder / "result.json", json.dumps({
        "outcome": "passed", "flutter_phases": ["initial", "restored"],
        "verified_ca": True, "real_identity_login": True,
        "postgres_and_catalog_restarted": True,
        "migration_metadata_unchanged": True, "logs_secret_scan": "passed",
        "storage_plugin": "mocked; persisted installation copied through private fixture",
        "ui_rendering": "not tested",
    }, indent=2))
    print(f"PASS acceptance; all NEW containers/networks/volume retained; manifest {folder}/manifest.json")


if __name__ == "__main__":
    main()
