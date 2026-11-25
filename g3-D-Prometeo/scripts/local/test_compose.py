"""Contrato de Compose renderizado, sin crear contenedores ni volúmenes."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
SCRIPT = Path(__file__).with_name("prepare_dev.py")


@unittest.skipUnless(shutil.which("docker"), "requiere docker compose")
class ComposeTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory(dir="/tmp/opencode")
        output = Path(cls.temp.name) / "dev state"
        subprocess.run([
            "python3", "-B", str(SCRIPT), "--host", "localhost", "--output-dir", str(output),
        ], check=True, capture_output=True)
        cls.output = output
        cls.environment = os.environ.copy()
        for name in cls.environment.copy():
            if name.startswith(("PROMETEO_", "POSTGRES_", "PUBLIC_", "JWT_", "DPOP_", "COMPOSE_")):
                del cls.environment[name]
        rendered = subprocess.run([
            "docker", "compose", "--env-file", str(output / "dev.env"),
            "config", "--format", "json",
        ], cwd=ROOT, env=cls.environment, check=True, capture_output=True, text=True)
        cls.config = json.loads(rendered.stdout)

    @classmethod
    def tearDownClass(cls):
        cls.temp.cleanup()

    def test_only_gateway_publishes_port(self):
        services = self.config["services"]
        self.assertEqual(set(services), {"postgres", "identity", "catalog", "gateway"})
        for name in ("postgres", "identity", "catalog"):
            self.assertFalse(services[name].get("ports"))
        self.assertEqual(len(services["gateway"]["ports"]), 1)
        published = services["gateway"]["ports"][0]
        self.assertEqual(str(published["published"]), "8443")
        self.assertEqual(published["target"], 443)
        self.assertTrue(all("container_name" not in service for service in services.values()))

    def test_catalog_uses_own_database_public_key_and_shared_identity_profile(self):
        catalog = self.config["services"]["catalog"]
        env = catalog["environment"]
        identity = self.config["services"]["identity"]["environment"]
        self.assertEqual(set(catalog["networks"]), {"api", "database"})
        for value in ("dbname=prometeo_catalog", "user=prometeo_catalog_service",
                      "sslmode=verify-full", "sslrootcert=/run/tls/ca.crt"):
            self.assertIn(value, env["CATALOG_DATABASE_URL"])
        for name in ("JWT_KEY_ID", "JWT_ISSUER", "PUBLIC_API_ORIGIN",
                     "DPOP_MAX_AGE_SECONDS"):
            self.assertEqual(env[name], identity[name])
        self.assertEqual(env["JWT_PUBLIC_KEY_FILE"], "/run/secrets/jwt_public.pem")
        self.assertNotIn("JWT_PRIVATE_KEY_FILE", env)
        self.assertEqual(env["CATALOG_TLS_CERT_FILE"], "/run/tls/catalog.crt")
        self.assertEqual(env["CATALOG_TLS_KEY_FILE"], "/run/tls/catalog.key")
        self.assertFalse(any("private.pem" in mount["source"]
                             for mount in catalog["volumes"]))

    def test_database_namespace_and_context_are_new(self):
        self.assertEqual(self.config["name"], "prometeologin")
        volume = self.config["volumes"]["identity_cluster_data"]
        self.assertEqual(volume["name"], "prometeologin_identity_cluster_data")
        build = self.config["services"]["postgres"]["build"]
        self.assertEqual(Path(build["context"]), ROOT)
        self.assertEqual(build["dockerfile"], "database/postgres/Dockerfile")
        self.assertNotIn("wrangler-state", json.dumps(self.config))
        self.assertNotIn("mongo-data", json.dumps(self.config))

    def test_tls_and_jwt_binds_are_private_and_read_only(self):
        for service in self.config["services"].values():
            for mount in service.get("volumes", []):
                if mount["type"] == "bind":
                    self.assertTrue(mount["read_only"])
                    self.assertFalse(mount.get("bind", {}).get("create_host_path", False))
                    self.assertTrue(Path(mount["source"]).exists())
        identity = self.config["services"]["identity"]
        self.assertEqual(identity["user"], f"{os.getuid()}:{os.getgid()}")
        env = identity["environment"]
        for value in ["host=postgres", "dbname=prometeo_identity",
                      "sslmode=verify-full", "sslrootcert=/run/tls/ca.crt"]:
            self.assertIn(value, env["IDENTITY_DATABASE_URL"])
        self.assertEqual(env["JWT_PRIVATE_KEY_FILE"], "/run/secrets/jwt_private.pem")
        self.assertEqual(env["IDENTITY_TLS_KEY_FILE"], "/run/tls/identity.key")
        self.assertEqual(env["PUBLIC_API_ORIGIN"], "https://localhost:8443")

    def test_no_fixtures_without_explicit_opt_in(self):
        env = self.config["services"]["postgres"]["environment"]
        self.assertEqual(env["PROMETEO_ENV"], "development")
        self.assertEqual(env["PROMETEO_ENABLE_DEVELOPMENT_FIXTURES"], "0")

    def test_missing_runtime_identity_blocks_rendering(self):
        env_file = self.output / "without-uid.env"
        env_file.write_text("".join(
            line for line in (self.output / "dev.env").read_text().splitlines(True)
            if not line.startswith("PROMETEO_RUNTIME_UID=")
        ))
        env_file.chmod(0o600)
        result = subprocess.run([
            "docker", "compose", "--env-file", str(env_file), "config", "--quiet",
        ], cwd=ROOT, env=self.environment, capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("PROMETEO_RUNTIME_UID", result.stderr)


if __name__ == "__main__":
    unittest.main()
