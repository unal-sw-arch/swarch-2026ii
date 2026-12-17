"""Pruebas de comportamiento; solo Python stdlib y openssl."""
from datetime import datetime
import json
import os
from pathlib import Path
import shutil
import stat
import subprocess
import tempfile
import unittest
from unittest import mock

import prepare_dev


SCRIPT = Path(__file__).with_name("prepare_dev.py")


class PrepareDevTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory(dir="/tmp/opencode")
        cls.output = Path(cls.temp.name) / "dev"
        cls.command = [
            "python3", str(SCRIPT), "--host", "192.0.2.24",
            "--host", "prometeo.test", "--cors-origin", "https://web.test:9443",
            "--output-dir", str(cls.output),
        ]
        cls.prepared = subprocess.run(cls.command, capture_output=True, text=True)

    @classmethod
    def tearDownClass(cls):
        cls.temp.cleanup()

    def test_prepares_configuration(self):
        self.assertEqual(self.prepared.returncode, 0, self.prepared.stderr)
        env = (self.output / "dev.env").read_text()
        self.assertIn("PUBLIC_API_ORIGIN=https://192.0.2.24:8443\n", env)
        self.assertIn("PROMETEO_ENABLE_DEVELOPMENT_FIXTURES=0\n", env)
        self.assertIn("PROMETEO_ENV=development\n", env)
        self.assertIn("REALTIME_HTTPS_PORT=9443\n", env)
        self.assertIn("REALTIME_HTTPS_BIND=0.0.0.0\n", env)
        self.assertIn("REALTIME_PUBLIC_ORIGIN=wss://192.0.2.24:9443\n", env)
        self.assertIn(f"PROMETEO_RUNTIME_UID={os.getuid()}\n", env)
        self.assertIn(f"PROMETEO_RUNTIME_GID={os.getgid()}\n", env)
        self.assertIn('"https://web.test:9443" "https://web.test:9443";',
                      (self.output / "nginx/cors_origins.conf").read_text())

    def test_loopback_host_keeps_wss_private_and_port_is_configurable(self):
        with tempfile.TemporaryDirectory(dir="/tmp/opencode") as temporary:
            output = Path(temporary) / "dev"
            subprocess.run([
                "python3", str(SCRIPT), "--host", "localhost",
                "--realtime-port", "9444", "--output-dir", str(output),
            ], check=True, capture_output=True)
            env = (output / "dev.env").read_text()
            self.assertIn("REALTIME_HTTPS_PORT=9444\n", env)
            self.assertIn("REALTIME_HTTPS_BIND=127.0.0.1\n", env)
            self.assertIn("REALTIME_PUBLIC_ORIGIN=wss://localhost:9444\n", env)
            text = subprocess.check_output([
                "openssl", "x509", "-in",
                str(output / "tls/gateway/gateway.crt"), "-noout", "-text",
            ], text=True)
            self.assertIn("DNS:localhost", text)

    def test_secrets_are_distinct_and_permissions_private(self):
        env = dict(line.split("=", 1) for line in
                   (self.output / "dev.env").read_text().splitlines())
        keys = ["POSTGRES_PASSWORD", "PROMETEO_IDENTITY_DB_PASSWORD",
                "PROMETEO_CATALOG_DB_PASSWORD", "PROMETEO_OPERATION_DB_PASSWORD"]
        self.assertEqual(len({env[key] for key in keys}), 4)
        self.assertTrue(all(len(env[key]) >= 32 for key in keys))
        for path in [self.output, *self.output.rglob("*")]:
            mode = stat.S_IMODE(path.stat().st_mode)
            self.assertEqual(mode, 0o700 if path.is_dir() else 0o600, path)

    def test_service_sans_and_distinct_keys(self):
        expected = {
            "gateway": ["IP Address:192.0.2.24", "DNS:prometeo.test", "DNS:localhost"],
            "identity": ["DNS:identity"],
            "postgres": ["DNS:postgres"],
            "catalog": ["DNS:catalog"],
            "operation": ["DNS:operation"],
            "realtime": ["DNS:realtime", "DNS:localhost",
                         "IP Address:192.0.2.24", "DNS:prometeo.test"],
        }
        public_keys = []
        for service, names in expected.items():
            folder = self.output / "tls" / service
            text = subprocess.check_output([
                "openssl", "x509", "-in", str(folder / f"{service}.crt"),
                "-noout", "-text",
            ], text=True)
            for name in names:
                self.assertIn(name, text)
            verified = subprocess.run([
                "openssl", "verify", "-CAfile", str(folder / "ca.crt"),
                str(folder / f"{service}.crt"),
            ], capture_output=True, text=True)
            self.assertEqual(verified.returncode, 0, verified.stderr)
            public_keys.append(subprocess.check_output([
                "openssl", "pkey", "-in", str(folder / f"{service}.key"), "-pubout",
            ]))
        self.assertEqual(len(set(public_keys)), 6)
        jwt = subprocess.check_output([
            "openssl", "pkey", "-in", str(self.output / "jwt/private.pem"),
            "-text", "-noout",
        ], text=True)
        self.assertIn("(3072 bit", jwt)

    def test_public_key_is_derived_from_existing_private_key(self):
        expected = subprocess.check_output([
            "openssl", "pkey", "-in", str(self.output / "jwt/private.pem"), "-pubout",
        ])
        self.assertEqual((self.output / "jwt/public.pem").read_bytes(), expected)

    def test_existing_identity_environment_is_extended_without_rotation(self):
        with tempfile.TemporaryDirectory(dir="/tmp/opencode") as temporary:
            output = Path(temporary) / "dev"
            command = ["python3", str(SCRIPT), "--host", "localhost",
                       "--output-dir", str(output)]
            subprocess.run(command, check=True, capture_output=True)
            for path in (output / "tls/catalog").iterdir():
                path.unlink()
            (output / "tls/catalog").rmdir()
            shutil.rmtree(output / "tls/operation")
            shutil.rmtree(output / "tls/realtime")
            for name in ("p2b.env", "operation.env", "services.env"):
                (output / "rabbitmq" / name).unlink()
            (output / "jwt/public.pem").unlink()
            before = {p: p.read_bytes() for p in output.rglob("*") if p.is_file()}
            subprocess.run(command, check=True, capture_output=True)
            self.assertEqual(before, {p: p.read_bytes() for p in before})
            self.assertTrue((output / "tls/catalog/catalog.crt").is_file())
            self.assertTrue((output / "tls/operation/operation.crt").is_file())
            self.assertTrue((output / "tls/realtime/realtime.crt").is_file())
            for name in ("p2b.env", "operation.env", "services.env"):
                self.assertTrue((output / "rabbitmq" / name).is_file())
            self.assertTrue((output / "jwt/public.pem").is_file())

    def test_partial_catalog_material_is_not_overwritten(self):
        key = self.output / "tls/catalog/catalog.key"
        original = key.read_bytes()
        try:
            key.unlink()
            before = {p: p.read_bytes() for p in self.output.rglob("*") if p.is_file()}
            result = subprocess.run(self.command, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse(key.exists())
            self.assertEqual(before, {p: p.read_bytes() for p in before})
        finally:
            key.write_bytes(original)
            key.chmod(0o600)

    def test_partial_operation_material_is_not_overwritten(self):
        key = self.output / "tls/operation/operation.key"
        original = key.read_bytes()
        try:
            key.unlink()
            before = {p: p.read_bytes() for p in self.output.rglob("*") if p.is_file()}
            result = subprocess.run(self.command, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse(key.exists())
            self.assertEqual(before, {p: p.read_bytes() for p in before})
        finally:
            key.write_bytes(original)
            key.chmod(0o600)

    def test_partial_realtime_material_is_not_overwritten(self):
        key = self.output / "tls/realtime/realtime.key"
        original = key.read_bytes()
        try:
            key.unlink()
            before = {p: p.read_bytes() for p in self.output.rglob("*") if p.is_file()}
            result = subprocess.run(self.command, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse(key.exists())
            self.assertEqual(before, {p: p.read_bytes() for p in before})
        finally:
            key.write_bytes(original)
            key.chmod(0o600)

    def test_mismatched_existing_public_key_is_rejected_without_overwrite(self):
        public = self.output / "jwt/public.pem"
        original = public.read_bytes()
        try:
            public.write_text("existing-unrelated-public-key\n")
            result = subprocess.run(self.command, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(public.read_text(), "existing-unrelated-public-key\n")
        finally:
            public.write_bytes(original)

    def test_v1_manifest_is_upgraded_in_place_and_reissues_public_certs(self):
        with tempfile.TemporaryDirectory(dir="/tmp/opencode") as temporary:
            output = Path(temporary) / "dev"
            subprocess.run([
                "python3", str(SCRIPT), "--host", "localhost",
                "--output-dir", str(output),
            ], check=True, capture_output=True)
            before = dict(line.split("=", 1) for line in
                          (output / "dev.env").read_text().splitlines())
            manifest = json.loads((output / "manifest.json").read_text())
            (output / "manifest.json").write_text(json.dumps({
                "version": 1, "hosts": ["192.0.2.24"], "port": 8443,
                "public_api_origin": "https://192.0.2.24:8443",
                "cors_origins": [], "development_fixtures": False,
                "runtime_uid": manifest["runtime_uid"],
                "runtime_gid": manifest["runtime_gid"],
            }))
            legacy = [line for line in (output / "dev.env").read_text().splitlines()
                      if not line.startswith(("REALTIME_", "PUBLIC_"))]
            (output / "dev.env").write_text("\n".join(legacy) + "\n")
            upgraded = subprocess.run([
                "python3", str(SCRIPT), "--host", "192.0.2.24",
                "--output-dir", str(output),
            ], capture_output=True, text=True)
            self.assertEqual(upgraded.returncode, 0, upgraded.stderr)
            env = dict(line.split("=", 1) for line in
                       (output / "dev.env").read_text().splitlines())
            self.assertEqual(env["PUBLIC_API_ORIGIN"], "https://192.0.2.24:8443")
            self.assertEqual(env["REALTIME_HTTPS_BIND"], "0.0.0.0")
            self.assertEqual(env["REALTIME_PUBLIC_ORIGIN"], "wss://192.0.2.24:9443")
            self.assertEqual(env["POSTGRES_PASSWORD"], before["POSTGRES_PASSWORD"])
            self.assertEqual(env["JWT_KEY_ID"], before["JWT_KEY_ID"])
            manifest = json.loads((output / "manifest.json").read_text())
            self.assertEqual(manifest["version"], 2)
            self.assertEqual(manifest["realtime_port"], 9443)
            for service in ("gateway", "realtime"):
                text = subprocess.check_output([
                    "openssl", "x509", "-in",
                    str(output / "tls" / service / f"{service}.crt"),
                    "-noout", "-text",
                ], text=True)
                self.assertIn("IP Address:192.0.2.24", text)
            backups = list((output / "backups").rglob("realtime.crt"))
            self.assertEqual(len(backups), 1)
            self.assertEqual(stat.S_IMODE(backups[0].stat().st_mode), 0o600)

    def test_repeat_preserves_every_file(self):
        before = {p: p.read_bytes() for p in self.output.rglob("*") if p.is_file()}
        result = subprocess.run(self.command, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(before, {p: p.read_bytes() for p in before})

    def test_service_certificates_pass_strict_chain_and_hostname_validation(self):
        for service, hostname in (
            ("gateway", "localhost"), ("identity", "identity"), ("postgres", "postgres"),
            ("catalog", "catalog"), ("operation", "operation"),
            ("realtime", "realtime"), ("realtime", "localhost"),
            ("reports", "reports"),
        ):
            folder = self.output / "tls" / service
            verified = subprocess.run([
                "openssl", "verify", "-x509_strict", "-purpose", "sslserver",
                "-verify_hostname", hostname, "-CAfile", str(folder / "ca.crt"),
                str(folder / f"{service}.crt"),
            ], capture_output=True, text=True)
            self.assertEqual(verified.returncode, 0, verified.stderr)

    def test_rabbitmq_certificate_is_a_strict_server_certificate(self):
        folder = self.output / "tls/rabbitmq"
        self.assertEqual((folder / "ca.crt").read_bytes(),
                         (self.output / "ca/ca.crt").read_bytes())
        self.assertFalse((folder / "private.key").exists())
        verified = subprocess.run([
            "openssl", "verify", "-x509_strict", "-purpose", "sslserver",
            "-verify_hostname", "rabbitmq", "-CAfile", str(folder / "ca.crt"),
            str(folder / "rabbitmq.crt"),
        ], capture_output=True, text=True)
        self.assertEqual(verified.returncode, 0, verified.stderr)
        text = subprocess.check_output([
            "openssl", "x509", "-in", str(folder / "rabbitmq.crt"), "-noout", "-text",
        ], text=True)
        self.assertIn("DNS:rabbitmq", text)
        self.assertNotIn("DNS:*", text)
        self.assertNotIn("IP Address:", text)
        self.assertIn("TLS Web Server Authentication", text)
        self.assertIn("Digital Signature", text)
        self.assertIn("prime256v1", text)
        dates = subprocess.check_output([
            "openssl", "x509", "-in", str(folder / "rabbitmq.crt"), "-noout", "-dates",
        ], text=True).splitlines()
        parsed = [datetime.strptime(line.split("=", 1)[1], "%b %d %H:%M:%S %Y %Z")
                  for line in dates]
        self.assertEqual((parsed[1] - parsed[0]).days, 365)

    def test_rabbitmq_certificate_rejects_foreign_ca_and_wrong_hostname(self):
        folder = self.output / "tls/rabbitmq"
        wrong_host = subprocess.run([
            "openssl", "verify", "-x509_strict", "-purpose", "sslserver",
            "-verify_hostname", "identity", "-CAfile", str(folder / "ca.crt"),
            str(folder / "rabbitmq.crt"),
        ], capture_output=True, text=True)
        self.assertNotEqual(wrong_host.returncode, 0)
        with tempfile.TemporaryDirectory(dir="/tmp/opencode") as temporary:
            foreign = Path(temporary) / "foreign"
            subprocess.run([
                "openssl", "req", "-x509", "-newkey", "ec", "-pkeyopt",
                "ec_paramgen_curve:P-256", "-nodes", "-keyout", str(foreign.with_suffix(".key")),
                "-out", str(foreign.with_suffix(".crt")), "-days", "1",
                "-subj", "/CN=foreign test CA",
            ], check=True, capture_output=True)
            verified = subprocess.run([
                "openssl", "verify", "-CAfile", str(foreign.with_suffix(".crt")),
                str(folder / "rabbitmq.crt"),
            ], capture_output=True, text=True)
            self.assertNotEqual(verified.returncode, 0)

    def test_rabbitmq_credentials_are_exact_private_and_not_leaked(self):
        folder = self.output / "rabbitmq"
        credentials = folder / "credentials.env"
        self.assertEqual(stat.S_IMODE(folder.stat().st_mode), 0o700)
        self.assertEqual(stat.S_IMODE(credentials.stat().st_mode), 0o600)
        lines = credentials.read_text().splitlines()
        self.assertEqual(len(lines), 4)
        values = dict(line.split("=", 1) for line in lines)
        self.assertEqual(set(values), {
            "PROMETEO_RABBITMQ_CLIENT_USER", "PROMETEO_RABBITMQ_CLIENT_PASSWORD",
            "PROMETEO_RABBITMQ_WORKER_USER", "PROMETEO_RABBITMQ_WORKER_PASSWORD",
        })
        self.assertEqual(values["PROMETEO_RABBITMQ_CLIENT_USER"], "prometeo_p1_client")
        self.assertEqual(values["PROMETEO_RABBITMQ_WORKER_USER"], "prometeo_p1_worker")
        passwords = [values["PROMETEO_RABBITMQ_CLIENT_PASSWORD"],
                     values["PROMETEO_RABBITMQ_WORKER_PASSWORD"]]
        for password in passwords:
            self.assertRegex(password, r"^[0-9a-f]{32}$")
        self.assertNotEqual(*passwords)
        visible = (self.prepared.stdout + self.prepared.stderr
                   + (self.output / "dev.env").read_text()
                   + (self.output / "manifest.json").read_text())
        for password in passwords:
            self.assertNotIn(password, visible)

    def test_integration_credentials_are_exact_private_shared_and_not_leaked(self):
        folder = self.output / "rabbitmq"
        self.assertEqual(stat.S_IMODE(folder.stat().st_mode), 0o700)
        files = {}
        for name, count in (("p2b.env", 4), ("operation.env", 14), ("services.env", 38)):
            path = folder / name
            self.assertEqual(stat.S_IMODE(path.stat().st_mode), 0o600, name)
            lines = path.read_text().splitlines()
            self.assertEqual(len(lines), count, name)
            files[name] = dict(line.split("=", 1) for line in lines)
        p2b, operation, services = files["p2b.env"], files["operation.env"], files["services.env"]
        self.assertEqual(p2b["PROMETEO_P2B_CLIENT_USER"], "prometeo_p2b_client")
        self.assertEqual(p2b["PROMETEO_P2B_WORKER_USER"], "prometeo_p2b_worker")
        for role, user in (("PUBLISHER", "prometeo_operation_publisher"),
                           ("CONSUMER", "prometeo_operation_events"),
                           ("SERVICE", "prometeo_operation_service"),
                           ("REALTIME", "prometeo_operation_realtime"),
                           ("CATALOG_PUBLISHER", "prometeo_catalog_publisher"),
                           ("CATALOG_CONSUMER", "prometeo_operation_catalog"),
                           ("REPORTS_CONSUMER", "prometeo_reports_consumer")):
            self.assertEqual(operation[f"PROMETEO_OPERATION_{role}_USER"], user)
        secrets = [p2b["PROMETEO_P2B_CLIENT_PASSWORD"],
                   p2b["PROMETEO_P2B_WORKER_PASSWORD"],
                   operation["PROMETEO_OPERATION_PUBLISHER_PASSWORD"],
                   operation["PROMETEO_OPERATION_CONSUMER_PASSWORD"],
                   operation["PROMETEO_OPERATION_SERVICE_PASSWORD"],
                   operation["PROMETEO_OPERATION_REALTIME_PASSWORD"],
                   operation["PROMETEO_OPERATION_CATALOG_PUBLISHER_PASSWORD"],
                   operation["PROMETEO_OPERATION_CATALOG_CONSUMER_PASSWORD"],
                   operation["PROMETEO_OPERATION_REPORTS_CONSUMER_PASSWORD"],
                   services["REPORTS_MONGO_ROOT_PASSWORD"],
                   services["REPORTS_MONGO_PASSWORD"]]
        for secret in secrets:
            self.assertRegex(secret, r"^[0-9a-f]{32}$")
        self.assertEqual(len(set(secrets)), 11)
        self.assertEqual(services["IDENTITY_RABBITMQ_URL"],
                         "amqps://rabbitmq:5671/prometeo-p2b-lab")
        self.assertEqual(services["REALTIME_RABBITMQ_URL"],
                         "amqps://rabbitmq:5671/prometeo-p2b-lab")
        self.assertEqual(services["OPERATION_RABBITMQ_URL"],
                         "amqps://rabbitmq:5671/prometeo-operation-lab")
        self.assertEqual(services["REALTIME_OPERATION_RABBITMQ_URL"],
                         "amqps://rabbitmq:5671/prometeo-operation-lab")
        self.assertEqual(services["OPERATION_PERMISSIONS_RABBITMQ_URL"],
                         "amqps://rabbitmq:5671/prometeo-operation-lab")
        self.assertEqual(services["CATALOG_RABBITMQ_URL"],
                         "amqps://rabbitmq:5671/prometeo-operation-lab")
        self.assertEqual(services["OPERATION_CATALOG_RABBITMQ_URL"],
                         "amqps://rabbitmq:5671/prometeo-operation-lab")
        self.assertEqual(services["REPORTS_RABBITMQ_URL"],
                         "amqps://rabbitmq:5671/prometeo-operation-lab")
        self.assertEqual(services["REPORTS_MONGO_ROOT_USER"],
                         "prometeo_reports_root")
        self.assertEqual(services["REPORTS_MONGO_USER"],
                         "prometeo_reports_service")
        self.assertEqual(services["REPORTS_MONGO_DATABASE"], "prometeo_reports")
        self.assertEqual(
            services["REPORTS_MONGO_URL"],
            "mongodb://prometeo_reports_service:"
            + services["REPORTS_MONGO_PASSWORD"]
            + "@mongo:27017/prometeo_reports?authSource=prometeo_reports")
        self.assertEqual(services["IDENTITY_RABBITMQ_USER"], "prometeo_p2b_worker")
        self.assertEqual(services["REALTIME_RABBITMQ_USER"], "prometeo_p2b_client")
        self.assertEqual(services["OPERATION_RABBITMQ_USER"],
                         "prometeo_operation_publisher")
        self.assertEqual(services["REALTIME_OPERATION_RABBITMQ_USER"],
                         "prometeo_operation_realtime")
        self.assertEqual(services["OPERATION_PERMISSIONS_RABBITMQ_USER"],
                         "prometeo_operation_service")
        self.assertEqual(services["CATALOG_RABBITMQ_USER"],
                         "prometeo_catalog_publisher")
        self.assertEqual(services["OPERATION_CATALOG_RABBITMQ_USER"],
                         "prometeo_operation_catalog")
        self.assertEqual(services["REPORTS_RABBITMQ_USER"],
                         "prometeo_reports_consumer")
        self.assertEqual(services["IDENTITY_RABBITMQ_PASSWORD"],
                         p2b["PROMETEO_P2B_WORKER_PASSWORD"])
        self.assertEqual(services["REALTIME_RABBITMQ_PASSWORD"],
                         p2b["PROMETEO_P2B_CLIENT_PASSWORD"])
        self.assertNotEqual(services["IDENTITY_RABBITMQ_PASSWORD"],
                            services["REALTIME_RABBITMQ_PASSWORD"])
        self.assertEqual(services["OPERATION_RABBITMQ_PASSWORD"],
                         operation["PROMETEO_OPERATION_PUBLISHER_PASSWORD"])
        self.assertEqual(services["REALTIME_OPERATION_RABBITMQ_PASSWORD"],
                         operation["PROMETEO_OPERATION_REALTIME_PASSWORD"])
        self.assertEqual(services["OPERATION_PERMISSIONS_RABBITMQ_PASSWORD"],
                         operation["PROMETEO_OPERATION_SERVICE_PASSWORD"])
        self.assertEqual(services["CATALOG_RABBITMQ_PASSWORD"],
                         operation["PROMETEO_OPERATION_CATALOG_PUBLISHER_PASSWORD"])
        self.assertEqual(services["OPERATION_CATALOG_RABBITMQ_PASSWORD"],
                         operation["PROMETEO_OPERATION_CATALOG_CONSUMER_PASSWORD"])
        self.assertEqual(services["REPORTS_RABBITMQ_PASSWORD"],
                         operation["PROMETEO_OPERATION_REPORTS_CONSUMER_PASSWORD"])
        for prefix in ("IDENTITY", "OPERATION", "REALTIME",
                       "REALTIME_OPERATION", "OPERATION_PERMISSIONS",
                       "OPERATION_CATALOG", "REPORTS"):
            self.assertEqual(services[f"{prefix}_RABBITMQ_TLS_CA"],
                             "/run/tls-rabbitmq/ca.crt")
        # Catálogo reutiliza la CA ya montada en /run/tls, sin bind adicional.
        self.assertEqual(services["CATALOG_RABBITMQ_TLS_CA"], "/run/tls/ca.crt")
        visible = (self.prepared.stdout + self.prepared.stderr
                   + (self.output / "dev.env").read_text()
                   + (self.output / "manifest.json").read_text())
        for secret in secrets:
            self.assertNotIn(secret, visible)

    def test_legacy_four_key_operation_file_is_extended_without_rotation(self):
        with tempfile.TemporaryDirectory(dir="/tmp/opencode") as temporary:
            output = Path(temporary) / "dev"
            command = ["python3", str(SCRIPT), "--host", "localhost",
                       "--output-dir", str(output)]
            subprocess.run(command, check=True, capture_output=True)
            folder = output / "rabbitmq"
            operation_lines = (folder / "operation.env").read_text().splitlines(True)
            services_lines = (folder / "services.env").read_text().splitlines(True)
            self.assertEqual(len(operation_lines), 14)
            self.assertEqual(len(services_lines), 38)
            (folder / "operation.env").write_text("".join(operation_lines[:4]))
            (folder / "services.env").write_text("".join(services_lines[:12]))
            before = {path: path.read_bytes() for path in output.rglob("*")
                      if path.is_file() and path.name not in ("operation.env", "services.env")}
            subprocess.run(command, check=True, capture_output=True)
            operation = (folder / "operation.env").read_text().splitlines(True)
            services = (folder / "services.env").read_text().splitlines(True)
            self.assertEqual(operation[:4], operation_lines[:4])
            self.assertEqual(services[:12], services_lines[:12])
            self.assertEqual(len(operation), 14)
            self.assertEqual(len(services), 38)
            operation_values = dict(line.strip().split("=", 1) for line in operation)
            services_values = dict(line.strip().split("=", 1) for line in services)
            self.assertEqual(operation_values["PROMETEO_OPERATION_SERVICE_USER"],
                             "prometeo_operation_service")
            self.assertEqual(operation_values["PROMETEO_OPERATION_REALTIME_USER"],
                             "prometeo_operation_realtime")
            self.assertEqual(services_values["OPERATION_PERMISSIONS_RABBITMQ_PASSWORD"],
                             operation_values["PROMETEO_OPERATION_SERVICE_PASSWORD"])
            self.assertEqual(services_values["REALTIME_OPERATION_RABBITMQ_PASSWORD"],
                             operation_values["PROMETEO_OPERATION_REALTIME_PASSWORD"])
            self.assertEqual(before, {path: path.read_bytes() for path in before})

    def test_partial_operation_role_is_not_overwritten(self):
        with tempfile.TemporaryDirectory(dir="/tmp/opencode") as temporary:
            output = Path(temporary) / "dev"
            command = ["python3", str(SCRIPT), "--host", "localhost",
                       "--output-dir", str(output)]
            subprocess.run(command, check=True, capture_output=True)
            folder = output / "rabbitmq"
            lines = (folder / "operation.env").read_text().splitlines(True)
            partial = "".join(line for line in lines
                              if not line.startswith("PROMETEO_OPERATION_SERVICE_USER="))
            (folder / "operation.env").write_text(partial)
            before = {path: path.read_bytes() for path in output.rglob("*") if path.is_file()}
            result = subprocess.run(command, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(before, {path: path.read_bytes() for path in before})

    def test_mismatched_permissions_credentials_are_not_overwritten(self):
        with tempfile.TemporaryDirectory(dir="/tmp/opencode") as temporary:
            output = Path(temporary) / "dev"
            command = ["python3", str(SCRIPT), "--host", "localhost",
                       "--output-dir", str(output)]
            subprocess.run(command, check=True, capture_output=True)
            folder = output / "rabbitmq"
            original = (folder / "services.env").read_text()
            values = dict(line.split("=", 1) for line in original.splitlines())
            values["OPERATION_PERMISSIONS_RABBITMQ_PASSWORD"] = "0" * 32
            (folder / "services.env").write_text(
                "".join(f"{key}={value}\n" for key, value in values.items()))
            before = {path: path.read_bytes() for path in output.rglob("*") if path.is_file()}
            result = subprocess.run(command, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(before, {path: path.read_bytes() for path in before})

    def test_legacy_operation_file_reuses_existing_services_secrets(self):
        with tempfile.TemporaryDirectory(dir="/tmp/opencode") as temporary:
            output = Path(temporary) / "dev"
            command = ["python3", str(SCRIPT), "--host", "localhost",
                       "--output-dir", str(output)]
            subprocess.run(command, check=True, capture_output=True)
            folder = output / "rabbitmq"
            operation_lines = (folder / "operation.env").read_text().splitlines(True)
            services = (folder / "services.env").read_text()
            (folder / "operation.env").write_text("".join(operation_lines[:4]))
            subprocess.run(command, check=True, capture_output=True)
            self.assertEqual((folder / "operation.env").read_text(),
                             "".join(operation_lines))
            self.assertEqual((folder / "services.env").read_text(), services)

    def test_legacy_services_file_is_extended_from_operation_secrets(self):
        with tempfile.TemporaryDirectory(dir="/tmp/opencode") as temporary:
            output = Path(temporary) / "dev"
            command = ["python3", str(SCRIPT), "--host", "localhost",
                       "--output-dir", str(output)]
            subprocess.run(command, check=True, capture_output=True)
            folder = output / "rabbitmq"
            operation = (folder / "operation.env").read_text()
            services_lines = (folder / "services.env").read_text().splitlines(True)
            (folder / "services.env").write_text("".join(services_lines[:12]))
            subprocess.run(command, check=True, capture_output=True)
            self.assertEqual((folder / "operation.env").read_text(), operation)
            extended = (folder / "services.env").read_text().splitlines(True)
            self.assertEqual(extended[:12], services_lines[:12])
            self.assertEqual(len(extended), 38)
            values = dict(line.strip().split("=", 1) for line in extended)
            self.assertEqual(values["REPORTS_RABBITMQ_USER"],
                             "prometeo_reports_consumer")
            self.assertEqual(values["REPORTS_MONGO_USER"],
                             "prometeo_reports_service")

    def test_integration_credentials_are_added_additively_and_keep_existing_secrets(self):
        folder = self.output / "rabbitmq"
        original = {name: (folder / name).read_bytes()
                    for name in ("p2b.env", "operation.env", "services.env")}
        try:
            (folder / "services.env").unlink()
            result = subprocess.run(self.command, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            regenerated = (folder / "services.env").read_text().splitlines()
            old = original["services.env"].decode().splitlines()
            old_values = dict(line.split("=", 1) for line in old)
            new_values = dict(line.split("=", 1) for line in regenerated)
            for key, value in old_values.items():
                if key.startswith("REPORTS_MONGO_"):
                    continue
                self.assertEqual(new_values[key], value, key)
            self.assertEqual(new_values["REPORTS_MONGO_USER"],
                             "prometeo_reports_service")
            self.assertNotEqual(new_values["REPORTS_MONGO_PASSWORD"],
                                old_values["REPORTS_MONGO_PASSWORD"])
            self.assertEqual(original["p2b.env"], (folder / "p2b.env").read_bytes())
            self.assertEqual(original["operation.env"],
                             (folder / "operation.env").read_bytes())
        finally:
            for name, content in original.items():
                (folder / name).write_bytes(content)
                (folder / name).chmod(0o600)

    def test_rabbitmq_material_is_added_additively_without_rotation(self):
        with tempfile.TemporaryDirectory(dir="/tmp/opencode") as temporary:
            output = Path(temporary) / "dev"
            command = ["python3", str(SCRIPT), "--host", "localhost",
                       "--output-dir", str(output)]
            subprocess.run(command, check=True, capture_output=True)
            shutil.rmtree(output / "tls/rabbitmq")
            for name in ("credentials.env", "p2b.env", "operation.env", "services.env"):
                (output / "rabbitmq" / name).unlink()
            (output / "rabbitmq").rmdir()
            before = {path: path.read_bytes() for path in output.rglob("*")
                      if path.is_file()}
            subprocess.run(command, check=True, capture_output=True)
            self.assertEqual(before, {path: path.read_bytes() for path in before})
            self.assertTrue((output / "tls/rabbitmq/rabbitmq.crt").is_file())
            self.assertTrue((output / "tls/rabbitmq/rabbitmq.key").is_file())
            self.assertTrue((output / "tls/rabbitmq/ca.crt").is_file())
            for name in ("credentials.env", "p2b.env", "operation.env", "services.env"):
                self.assertTrue((output / "rabbitmq" / name).is_file())

    def test_partial_rabbitmq_material_is_not_overwritten(self):
        key = self.output / "tls/rabbitmq/rabbitmq.key"
        original = key.read_bytes()
        try:
            key.unlink()
            before = {path: path.read_bytes() for path in self.output.rglob("*")
                      if path.is_file()}
            result = subprocess.run(self.command, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse(key.exists())
            self.assertEqual(before, {path: path.read_bytes() for path in before})
        finally:
            key.write_bytes(original)
            key.chmod(0o600)

    def test_invalid_existing_broker_credentials_are_not_overwritten(self):
        credentials = self.output / "rabbitmq/credentials.env"
        original = credentials.read_bytes()
        try:
            credentials.write_text("PROMETEO_RABBITMQ_CLIENT_USER=prometeo_p1_client\n")
            result = subprocess.run(self.command, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(credentials.read_text(),
                             "PROMETEO_RABBITMQ_CLIENT_USER=prometeo_p1_client\n")
        finally:
            credentials.write_bytes(original)
            credentials.chmod(0o600)

    def test_additive_host_reissues_long_lived_certs_without_rotation(self):
        with tempfile.TemporaryDirectory(dir="/tmp/opencode") as temporary:
            output = Path(temporary) / "dev"
            base = ["python3", str(SCRIPT), "--host", "192.0.2.24",
                    "--output-dir", str(output)]
            subprocess.run(base, check=True, capture_output=True)
            before = dict(line.split("=", 1) for line in
                          (output / "dev.env").read_text().splitlines())
            result = subprocess.run(base + ["--host", "prometeo.example"],
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            env = dict(line.split("=", 1) for line in
                       (output / "dev.env").read_text().splitlines())
            self.assertEqual(env["POSTGRES_PASSWORD"], before["POSTGRES_PASSWORD"])
            self.assertEqual(env["JWT_KEY_ID"], before["JWT_KEY_ID"])
            self.assertEqual(env["PUBLIC_API_ORIGIN"], "https://192.0.2.24:8443")
            for service in ("gateway", "realtime"):
                text = subprocess.check_output([
                    "openssl", "x509", "-in",
                    str(output / "tls" / service / f"{service}.crt"),
                    "-noout", "-text",
                ], text=True)
                self.assertIn("DNS:prometeo.example", text)
            self.assertTrue(list((output / "backups").rglob("gateway.crt")))
            self.assertTrue(list((output / "backups").rglob("realtime.crt")))

    def test_enabling_fixtures_on_existing_material_requires_overwrite(self):
        with tempfile.TemporaryDirectory(dir="/tmp/opencode") as temporary:
            output = Path(temporary) / "dev"
            base = ["python3", str(SCRIPT), "--host", "localhost",
                    "--output-dir", str(output)]
            subprocess.run(base, check=True, capture_output=True)
            before = (output / "dev.env").read_bytes()
            result = subprocess.run(base + ["--enable-development-fixtures"],
                                    capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("--overwrite", result.stderr)
            self.assertEqual(before, (output / "dev.env").read_bytes())

    def test_missing_host_and_invalid_origin_rejected(self):
        cases = [
            ["--output-dir", str(self.output)],
            ["--host", "bad/name", "--output-dir", str(self.output)],
            ["--host", "ok.test", "--cors-origin", "*"],
            ["--host", "ok.test", "--cors-origin", "https://web.test/path"],
            ["--host", "ok.test", "--cors-origin", "https://web.test\n"],
            ["--host", "fe80::1%eth0"],
            ["--host", "ok.test", "--port", "70000"],
        ]
        for index, args in enumerate(cases):
            result = subprocess.run(["python3", str(SCRIPT), *args, "--output-dir",
                                     str(Path(self.temp.name) / f"invalid-{index}")],
                                    capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0, args)

    def test_manifest_contains_no_passwords(self):
        manifest = json.loads((self.output / "manifest.json").read_text())
        self.assertEqual(manifest["hosts"], ["192.0.2.24", "prometeo.test"])
        self.assertNotIn("password", json.dumps(manifest).lower())

    def test_root_and_missing_posix_identity_are_rejected(self):
        with mock.patch("prepare_dev.os.getuid", return_value=0):
            with self.assertRaisesRegex(ValueError, "root"):
                prepare_dev.runtime_identity()
        with mock.patch("prepare_dev.os.getuid", None):
            with self.assertRaisesRegex(ValueError, "Linux"):
                prepare_dev.runtime_identity()

    def test_incomplete_material_is_not_regenerated_implicitly(self):
        key = self.output / "jwt/private.pem"
        original = key.read_bytes()
        try:
            key.unlink()
            result = subprocess.run(self.command, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse(key.exists())
        finally:
            key.write_bytes(original)
            key.chmod(0o600)

    def test_lock_prevents_a_concurrent_writer(self):
        lock = self.output / ".prepare.lock"
        try:
            lock.touch(mode=0o600)
            result = subprocess.run(self.command, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertTrue(lock.exists())
        finally:
            lock.unlink()

    def test_unrecognized_output_is_not_changed(self):
        output = Path(self.temp.name) / "unrecognized"
        output.mkdir(mode=0o755)
        marker = output / "user-work"
        marker.write_text("do not change")
        result = subprocess.run([
            "python3", str(SCRIPT), "--host", "ok.test", "--output-dir", str(output),
            "--overwrite",
        ], capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(marker.read_text(), "do not change")
        self.assertEqual(stat.S_IMODE(output.stat().st_mode), 0o755)

    def test_reuse_rejects_keys_with_relaxed_permissions(self):
        key = self.output / "jwt/private.pem"
        try:
            key.chmod(0o644)
            result = subprocess.run(self.command, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(stat.S_IMODE(key.stat().st_mode), 0o644)
        finally:
            key.chmod(0o600)

    def test_explicit_rotation_preserves_old_material_in_private_backup(self):
        output = Path(self.temp.name) / "rotation"
        command = ["python3", str(SCRIPT), "--host", "::1", "--output-dir", str(output),
                   "--enable-development-fixtures"]
        subprocess.run(command, check=True, capture_output=True)
        before = (output / "jwt/private.pem").read_bytes()
        before_broker_cert = (output / "tls/rabbitmq/rabbitmq.crt").read_bytes()
        before_credentials = (output / "rabbitmq/credentials.env").read_bytes()
        before_realtime_cert = (output / "tls/realtime/realtime.crt").read_bytes()
        before_integration = (output / "rabbitmq/services.env").read_bytes()
        subprocess.run(command + ["--overwrite"], check=True, capture_output=True)
        self.assertNotEqual(before, (output / "jwt/private.pem").read_bytes())
        self.assertNotEqual(before_broker_cert,
                            (output / "tls/rabbitmq/rabbitmq.crt").read_bytes())
        self.assertNotEqual(before_credentials,
                            (output / "rabbitmq/credentials.env").read_bytes())
        self.assertNotEqual(before_realtime_cert,
                            (output / "tls/realtime/realtime.crt").read_bytes())
        self.assertNotEqual(before_integration,
                            (output / "rabbitmq/services.env").read_bytes())
        backups = list((output / "backups").iterdir())
        self.assertEqual(len(backups), 1)
        self.assertEqual(before, (backups[0] / "jwt/private.pem").read_bytes())
        env = (output / "dev.env").read_text()
        self.assertIn("PROMETEO_ENABLE_DEVELOPMENT_FIXTURES=1\n", env)
        self.assertIn("PUBLIC_API_ORIGIN=https://[::1]:8443\n", env)


if __name__ == "__main__":
    unittest.main()
