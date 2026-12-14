"""Real P2a acceptance on NEW retained Docker resources; never cleans up.

Run from any directory: python3 -B services/identity/tests/run_sessions_e2e.py
Requires Docker, OpenSSL and the already provisioned Flutter SDK/cache.
No production resources, .local, host installs or normative contracts are changed.
"""
import base64
import importlib.util
import json
import os
from pathlib import Path
import re
import secrets
import shlex
import shutil
import socket
import ssl
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "scripts/tests"))
from dpop_client import IdentityClient, Installation, decode_segment


def private(path, value):
    path.write_text(value)
    path.chmod(0o600)
    return path


class Fixture:
    def __init__(self):
        os.umask(0o077)
        self.folder = Path(tempfile.mkdtemp(prefix="identity-sessions-", dir="/tmp/opencode"))
        self.prefix = "identity-sessions-" + secrets.token_hex(6)
        self.names = {key: f"{self.prefix}-{key}" for key in
                      ("postgres", "identity", "gateway", "ctest")}
        self.images = {key: f"{self.prefix}-{key}:acceptance" for key in
                       ("postgres", "identity", "test", "gateway")}
        self.api, self.dbnet = self.prefix + "-api", self.prefix + "-dbnet"
        self.volume = self.prefix + "-data"
        with socket.socket() as reservation:
            reservation.bind(("127.0.0.1", 0))
            self.port = reservation.getsockname()[1]
        self.origin = f"https://localhost:{self.port}"
        self.records = []
        self.results = {}
        self.sensitive = []
        self.manifest = {"folder": str(self.folder), "project": self.prefix,
                         "origin": self.origin, "containers": self.names,
                         "images": self.images, "networks": [self.api, self.dbnet],
                         "volume": self.volume, "cleanup": "none; all resources retained"}
        self.save()
        print(f"MANIFEST {self.folder}/manifest.json", flush=True)

    def save(self):
        private(self.folder / "manifest.json", json.dumps(self.manifest, indent=2))
        private(self.folder / "commands.json", json.dumps(self.records, indent=2))
        private(self.folder / "results.json", json.dumps(self.results, indent=2))

    def command(self, args, *, label=None, env=None, cwd=None, timeout=1800):
        label = label or f"command-{len(self.records):03}"
        result = subprocess.run(args, env=env, cwd=cwd, text=True,
                                capture_output=True, timeout=timeout)
        # Credentials stay in private env files, never command arguments.
        self.records.append({"command": shlex.join(map(str, args)),
                             "cwd": str(cwd or ROOT), "exit": result.returncode,
                             "log": f"{label}.log"})
        private(self.folder / f"{label}.log", result.stdout + result.stderr)
        self.save()
        if result.returncode:
            raise RuntimeError(f"{label}: exit {result.returncode}; see private log")
        return result.stdout

    def envfile(self, name, values):
        return private(self.folder / name,
                       "".join(f"{key}={value}\n" for key, value in values.items()))

    def wait(self, fn, label):
        deadline = time.monotonic() + 100
        while time.monotonic() < deadline:
            try:
                if fn():
                    return
            except (OSError, RuntimeError):
                pass
            time.sleep(1)
        raise RuntimeError(f"readiness timeout: {label}")

    def database_ready(self):
        return self.command(["docker", "exec", "-u", "postgres", self.names["postgres"],
                             "sh", "-c",
                             'test -f "$PGDATA/.prometeo_initialized" && pg_isready -q'],
                            label="db-readiness").strip() == ""

    def healthy(self):
        return self.client.request("GET", "/health")[0] == 200

    def sql(self, statement):
        return self.command(["docker", "exec", "-u", "postgres", self.names["postgres"],
                             "psql", "-X", "-At", "-v", "ON_ERROR_STOP=1", "-d",
                             "prometeo_identity", "-c", statement]).strip()

    def build_and_start(self):
        spec = importlib.util.spec_from_file_location("sessions_tls", ROOT / "scripts/local/dev_tls.py")
        tls = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(tls)
        tls.generate_material(self.folder, ["localhost"])
        for key, context, extra in (
            ("postgres", ROOT, ["-f", str(ROOT / "database/postgres/Dockerfile")]),
            ("test", ROOT / "services/identity", ["--target", "test"]),
            ("identity", ROOT / "services/identity", []),
            ("gateway", ROOT / "api_gateway", ["--target", "runtime"]),
        ):
            self.command(["docker", "build", *extra, "-t", self.images[key], str(context)],
                         label=f"build-{key}")
        values = {"POSTGRES_USER": "postgres", "POSTGRES_DB": "postgres",
                  "POSTGRES_PASSWORD": secrets.token_urlsafe(32), "PROMETEO_ENV": "development",
                  "PROMETEO_ENABLE_DEVELOPMENT_FIXTURES": "1"}
        self.passwords = {}
        for domain in ("identity", "catalog", "operation"):
            self.passwords[domain] = secrets.token_urlsafe(32)
            values[f"PROMETEO_{domain.upper()}_DB_USER"] = f"sessions_{domain}"
            values[f"PROMETEO_{domain.upper()}_DB_PASSWORD"] = self.passwords[domain]
        pg_env = self.envfile("postgres.env", values)
        self.sensitive.extend([values["POSTGRES_PASSWORD"], *self.passwords.values()])
        self.command(["docker", "network", "create", self.api])
        self.command(["docker", "network", "create", "--internal", self.dbnet])
        self.command(["docker", "volume", "create", self.volume])
        self.command(["docker", "run", "-d", "--name", self.names["postgres"],
                      "--network", self.dbnet, "--network-alias", "postgres",
                      "--env-file", str(pg_env), "-v",
                      f"{self.volume}:/var/lib/postgresql/data", "-v",
                      f"{self.folder}/tls/postgres:/run/tls_source:ro", self.images["postgres"]])
        self.wait(self.database_ready, "migrated and seeded PostgreSQL")
        self.database_url = (
            "host=postgres dbname=prometeo_identity user=sessions_identity "
            f"password={self.passwords['identity']} sslmode=verify-full sslrootcert=/run/tls/ca.crt")
        identity_env = self.envfile("identity.env", {
            "IDENTITY_DATABASE_URL": self.database_url,
            "IDENTITY_TLS_CERT_FILE": "/run/tls/identity.crt",
            "IDENTITY_TLS_KEY_FILE": "/run/tls/identity.key",
            "JWT_PRIVATE_KEY_FILE": "/run/secrets/jwt.pem", "JWT_KEY_ID": "sessions-e2e",
            "JWT_ISSUER": "prometeo-sessions-e2e", "PUBLIC_API_ORIGIN": self.origin,
            "DPOP_MAX_AGE_SECONDS": "60"})
        self.command(["docker", "run", "-d", "--name", self.names["identity"],
                      "--user", f"{os.getuid()}:{os.getgid()}", "--network", self.dbnet,
                      "--network-alias", "identity", "--env-file", str(identity_env), "-v",
                      f"{self.folder}/tls/identity:/run/tls:ro", "-v",
                      f"{self.folder}/jwt/private.pem:/run/secrets/jwt.pem:ro", self.images["identity"]])
        self.command(["docker", "network", "connect", "--alias", "identity",
                      self.api, self.names["identity"]])
        # Use the real gateway template minus ONLY catalog locations: no catalog
        # service is necessary or started in this acceptance.
        template = (ROOT / "api_gateway/default.conf.template").read_text()
        template, count = re.subn(
            r"    location = /api/v1/catalog/health \{.*?\n    \}\n"
            r"    location ~ \^/api/v1/catalog.*?\n    \}\n", "", template, flags=re.S)
        if count != 1:
            raise RuntimeError("gateway template changed; cannot isolate identity safely")
        private(self.folder / "gateway.template", template)
        private(self.folder / "cors.conf", "")
        self.command(["docker", "run", "-d", "--name", self.names["gateway"],
                      "--network", self.api, "-e", f"PUBLIC_API_AUTHORITY=localhost:{self.port}",
                      "-p", f"127.0.0.1:{self.port}:443", "-v",
                      f"{self.folder}/tls/gateway:/run/tls:ro", "-v",
                      f"{self.folder}/gateway.template:/etc/nginx/templates/default.conf.template:ro",
                      "-v", f"{self.folder}/cors.conf:/etc/nginx/cors/origins.conf:ro",
                      self.images["gateway"]])
        self.client = IdentityClient(self.origin, self.folder / "ca/ca.crt")
        self.wait(self.healthy, "verified HTTPS gateway to identity")

    def suites(self):
        self.command(["docker", "exec", "-u", "postgres", "-e", "PGUSER=postgres",
                      "-e", "PGHOST=/var/run/postgresql", "-e", "PROMETEO_POSTGRES_INTEGRATION=1",
                      self.names["postgres"], "python3", "-B", "-m", "unittest", "discover",
                      "-s", "/opt/prometeo/postgres/tests", "-p", "integration_postgres.py", "-v"],
                     label="postgres-python")
        env = self.envfile("ctest.env", {"IDENTITY_ALLOW_DATABASE_TESTS": "1",
                                        "IDENTITY_TEST_DATABASE_URL": self.database_url})
        self.command(["docker", "run", "--name", self.names["ctest"], "--network", self.dbnet,
                      "--env-file", str(env), "-v", f"{self.folder}/tls/identity:/run/tls:ro",
                      self.images["test"], "ctest", "--test-dir", "/build", "--output-on-failure"],
                     label="ctest-real")
        env = dict(os.environ, PROMETEO_IDENTITY_E2E="1", IDENTITY_TEST_ORIGIN=self.origin,
                   IDENTITY_TEST_CA=str(self.folder / "ca/ca.crt"),
                   IDENTITY_TEST_JWT_PRIVATE_KEY=str(self.folder / "jwt/private.pem"),
                   IDENTITY_TEST_EVIDENCE_DIR=str(self.folder))
        self.command([sys.executable, "-B", "-m", "unittest", "discover",
                      "-s", str(ROOT / "scripts/tests"), "-p", "test_identity_e2e.py", "-v"],
                     env=env, label="https-python")
        self.results["real_suites"] = ["PostgreSQL Python", "CTest including identity_postgres",
                                       "HTTPS Python"]
        self.save()

    def persistence_and_database_failure(self):
        first, second = [Installation(self.folder, name) for name in ("restart-first", "restart-second")]
        tokens = []
        for installation in (first, second):
            status, _, body = self.client.login(installation, "admin", "admin", "admin")
            assert status == 200
            tokens.append(body["token"])
        sids = [json.loads(decode_segment(token.split(".")[1]))["sid"] for token in tokens]
        assert sids[0] != sids[1]
        path = "/api/v1/auth/logout"
        assert self.client.request("POST", path, headers={
            "Authorization": "DPoP " + tokens[0], "X-Prometeo-Client": "admin",
            "DPoP": first.proof("POST", self.origin + path, tokens[0])})[0] == 204
        versions = "SELECT version,checksum,applied_at FROM prometeo_migrations.versions ORDER BY version"
        before = self.sql(versions)
        snapshot = f"SELECT sid,user_id,client,jkt,issued_at,expires_at,revoked_at FROM sessions WHERE sid IN ('{sids[0]}','{sids[1]}') ORDER BY sid"
        rows = self.sql(snapshot)
        self.command(["docker", "stop", "--time", "10", self.names["postgres"]])
        assert self.client.session(second, tokens[1], "admin")[0:3:2] == (
            503, {"error": "DATABASE_UNAVAILABLE"})
        assert self.client.login(second, "admin", "admin", "admin")[0] == 503
        assert self.client.request("POST", path, headers={
            "Authorization": "DPoP " + tokens[1], "X-Prometeo-Client": "admin",
            "DPoP": second.proof("POST", self.origin + path, tokens[1])})[0] == 503
        self.command(["docker", "start", self.names["postgres"]])
        self.wait(self.database_ready, "same database after stop/start")
        self.command(["docker", "restart", "--time", "10", self.names["identity"]])
        self.wait(self.healthy, "same identity after restart")
        assert before == self.sql(versions)
        assert rows == self.sql(snapshot)
        assert self.client.session(first, tokens[0], "admin")[0] == 401
        assert self.client.session(second, tokens[1], "admin")[0] == 200
        self.results["persistence"] = {"distinct_sids": True, "revoked_401": True,
                                       "other_200": True, "rows_and_migrations_unchanged": True,
                                       "database_stopped_login_session_logout_503": True}
        self.sensitive.extend(tokens)
        self.save()

    def flutter(self):
        source = ROOT / "apps/packages/device_auth"
        target = self.folder / "device_auth"
        shutil.copytree(source, target,
                        ignore=shutil.ignore_patterns("build", ".dart_tool", ".git", "ephemeral"))
        (target / ".dart_tool").mkdir()
        config = json.loads((source / ".dart_tool/package_config.json").read_text())
        for package in config["packages"]:
            if package["name"] == "device_auth":
                package["rootUri"] = target.as_uri()
            elif not package["rootUri"].startswith("file:"):
                package["rootUri"] = (source / ".dart_tool" / package["rootUri"]).resolve().as_uri()
        private(target / ".dart_tool/package_config.json", json.dumps(config))
        shutil.copy2(source / ".dart_tool/package_graph.json", target / ".dart_tool/package_graph.json")
        defines = private(self.folder / "flutter-defines.json", json.dumps({
            "IDENTITY_INTEGRATION": True, "RESTAURANT_API_URL": self.origin,
            "PROMETEO_CA_CERT_BASE64": base64.b64encode((self.folder / "ca/ca.crt").read_bytes()).decode()}))
        self.command(["flutter", "test", "--no-pub", "--reporter", "expanded",
                      f"--dart-define-from-file={defines}", "test/identity_integration_test.dart"],
                     cwd=target, label="flutter", timeout=300)
        self.results["flutter"] = "4 real HTTPS tests; MemoryStorage simulated; no UI/device test"
        self.save()

    def tls_checks(self):
        # Independent client verifies gateway chain and rejects absent CA/wrong host.
        for context, hostname in ((ssl.create_default_context(), "localhost"),
                                  (ssl.create_default_context(cafile=str(self.folder / "ca/ca.crt")),
                                   "wrong-host.invalid")):
            try:
                with socket.create_connection(("127.0.0.1", self.port), timeout=5) as sock:
                    with context.wrap_socket(sock, server_hostname=hostname):
                        raise AssertionError("untrusted TLS accepted")
            except ssl.SSLCertVerificationError:
                pass
        # Negative check on the NEW gateway's generated config only: identity's
        # certificate must not be accepted for another upstream hostname.
        config = "/etc/nginx/conf.d/default.conf"
        gateway = self.names["gateway"]
        try:
            self.command(["docker", "exec", gateway, "sed", "-i",
                          "s/proxy_ssl_name identity;/proxy_ssl_name wrong-host.invalid;/", config])
            self.command(["docker", "exec", gateway, "nginx", "-s", "reload"])
            self.wait(lambda: self.client.request("GET", "/health")[0] == 502,
                      "gateway rejects wrong identity TLS hostname")
        finally:
            self.command(["docker", "exec", gateway, "sed", "-i",
                          "s/proxy_ssl_name wrong-host.invalid;/proxy_ssl_name identity;/", config])
            self.command(["docker", "exec", gateway, "nginx", "-s", "reload"])
            self.wait(self.healthy, "gateway restored after TLS negative test")
        self.results["tls"] = ("HTTPS CA/hostname verified; untrusted CA/wrong hostname rejected; "
                               "gateway rejects wrong identity hostname (502), restored (200); "
                               "DB TLS negatives in Python suite")
        self.save()

    def retain_logs(self):
        for key in ("postgres", "identity", "gateway"):
            result = subprocess.run(["docker", "logs", self.names[key]],
                                    capture_output=True, text=True)
            private(self.folder / f"service-{key}.log", result.stdout + result.stderr)
            if result.returncode:
                self.results[f"{key}_logs"] = "unavailable (container may not have started)"
            elif any(secret in result.stdout + result.stderr for secret in
                     [*self.sensitive, "-----BEGIN PRIVATE KEY-----"]):
                self.results[f"{key}_logs"] = "sensitive value detected; private log retained"
                self.results["outcome"] = "failed"
                raise RuntimeError(f"sensitive value in {key} logs (value suppressed)")
            else:
                self.results[f"{key}_logs"] = "retained; known secret scan passed"


def main():
    fixture = Fixture()
    try:
        fixture.build_and_start()
        fixture.suites()
        fixture.persistence_and_database_failure()
        fixture.tls_checks()
        fixture.flutter()
        fixture.results["outcome"] = "passed"
    except Exception as error:
        fixture.results["outcome"] = "failed"
        fixture.results["failure"] = str(error)
        raise
    finally:
        try:
            fixture.retain_logs()
        finally:
            fixture.save()
            print(f"RETAINED {fixture.folder}/manifest.json", flush=True)


if __name__ == "__main__":
    main()
