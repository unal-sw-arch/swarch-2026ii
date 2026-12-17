"""Contrato de Compose renderizado, sin crear contenedores ni volúmenes."""
import json
import os
from pathlib import Path
import shutil
import stat
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
SCRIPT = Path(__file__).with_name("prepare_dev.py")
RABBITMQ_DIR = ROOT / "infrastructure" / "rabbitmq"
ENTRYPOINT_SCRIPT = RABBITMQ_DIR / "entrypoint.sh"
ENTRYPOINT_TARGET = "/usr/local/bin/prometeo-rabbitmq-entrypoint.sh"
ENABLED_PLUGINS = RABBITMQ_DIR / "enabled_plugins"
RABBITMQ_IMAGE = (
    "rabbitmq:4.4.1@sha256:"
    "aa82e78ca0dfa59f4eeb9e8086ac7b5c8e0b31a7bb978d948c6d32756802fb27"
)
RABBITMQ_VHOST = "prometeo-p1-lab"


def resolve(path):
    """Ruta real aunque el destino aún no exista (antes de preparar TLS)."""
    return Path(os.path.realpath(path))


def parse_duration(text):
    """Convierte las duraciones de Compose ("60s", "1m30s") a segundos."""
    units = {"h": 3600, "m": 60, "s": 1, "ms": 0.001}
    total, number = 0.0, ""
    for character in str(text):
        if character.isdigit() or character == ".":
            number += character
            continue
        total += float(number) * units[character]
        number = ""
    return total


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
            "--profile", "realtime", "config", "--format", "json",
        ], cwd=ROOT, env=cls.environment, check=True, capture_output=True, text=True)
        cls.config = json.loads(rendered.stdout)

    @classmethod
    def tearDownClass(cls):
        cls.temp.cleanup()

    def test_only_gateway_and_realtime_publish_ports(self):
        services = self.config["services"]
        self.assertEqual(
            set(services), {"postgres", "identity", "catalog", "operation", "gateway",
                            "rabbitmq", "realtime", "reports", "mongo",
                            "discovery"})
        for name in ("postgres", "identity", "catalog", "operation", "rabbitmq",
                     "reports", "mongo", "discovery"):
            self.assertFalse(services[name].get("ports"))
        self.assertEqual(len(services["gateway"]["ports"]), 1)
        published = services["gateway"]["ports"][0]
        self.assertEqual(str(published["published"]), "8443")
        self.assertEqual(published["target"], 443)
        self.assertEqual(len(services["realtime"]["ports"]), 1)
        realtime = services["realtime"]["ports"][0]
        self.assertEqual(str(realtime["published"]), "9443")
        self.assertEqual(realtime["target"], 8443)
        self.assertEqual(realtime["host_ip"], "127.0.0.1")
        self.assertEqual(realtime["protocol"], "tcp")
        self.assertEqual(services["realtime"]["profiles"], ["realtime"])
        self.assertTrue(all("container_name" not in service for service in services.values()))

    def test_discovery_uses_host_network_and_advertises_shared_origin(self):
        discovery = self.config["services"]["discovery"]
        self.assertEqual(discovery["network_mode"], "host")
        self.assertNotIn("networks", discovery)
        self.assertNotIn("ports", discovery)
        env = discovery["environment"]
        identity = self.config["services"]["identity"]["environment"]
        self.assertEqual(env["PUBLIC_API_ORIGIN"], identity["PUBLIC_API_ORIGIN"])
        self.assertEqual(env["REALTIME_PUBLIC_ORIGIN"], "wss://localhost:9443")
        self.assertEqual(env["PROMETEO_DISCOVERY_PORT"], "5354")
        self.assertTrue(discovery["read_only"])

    def test_catalog_uses_own_database_public_key_and_shared_identity_profile(self):
        catalog = self.config["services"]["catalog"]
        env = catalog["environment"]
        identity = self.config["services"]["identity"]["environment"]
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
        credentials = dict(line.split("=", 1) for line in
                           (self.output / "rabbitmq/services.env").read_text().splitlines())
        for name in ("CATALOG_RABBITMQ_URL", "CATALOG_RABBITMQ_USER",
                     "CATALOG_RABBITMQ_PASSWORD", "CATALOG_RABBITMQ_TLS_CA"):
            self.assertEqual(env[name], credentials[name])
        self.assertEqual(env["CATALOG_RABBITMQ_URL"],
                         "amqps://rabbitmq:5671/prometeo-operation-lab")
        self.assertEqual(env["CATALOG_RABBITMQ_USER"], "prometeo_catalog_publisher")
        # Reutiliza la CA ya montada en /run/tls; no añade otro bind de broker.
        self.assertEqual(env["CATALOG_RABBITMQ_TLS_CA"], "/run/tls/ca.crt")
        self.assertEqual(catalog["depends_on"]["rabbitmq"]["condition"],
                         "service_healthy")
        self.assertFalse(any(mount["target"] == "/run/tls-rabbitmq/ca.crt"
                             for mount in catalog["volumes"]))

    def test_operation_uses_own_database_public_key_and_shared_identity_profile(self):
        operation = self.config["services"]["operation"]
        env = operation["environment"]
        identity = self.config["services"]["identity"]["environment"]
        for value in ("dbname=prometeo_operation", "user=prometeo_operation_service",
                      "sslmode=verify-full", "sslrootcert=/run/tls/ca.crt"):
            self.assertIn(value, env["OPERATION_DATABASE_URL"])
        for name in ("JWT_KEY_ID", "JWT_ISSUER", "PUBLIC_API_ORIGIN",
                     "DPOP_MAX_AGE_SECONDS"):
            self.assertEqual(env[name], identity[name])
        self.assertEqual(env["JWT_PUBLIC_KEY_FILE"], "/run/secrets/jwt_public.pem")
        self.assertNotIn("JWT_PRIVATE_KEY_FILE", env)
        self.assertEqual(env["OPERATION_TLS_CERT_FILE"], "/run/tls/operation.crt")
        self.assertEqual(env["OPERATION_TLS_KEY_FILE"], "/run/tls/operation.key")
        credentials = dict(line.split("=", 1) for line in
                           (self.output / "rabbitmq/services.env").read_text().splitlines())
        for name in ("OPERATION_RABBITMQ_URL", "OPERATION_RABBITMQ_USER",
                     "OPERATION_RABBITMQ_PASSWORD", "OPERATION_RABBITMQ_TLS_CA"):
            self.assertEqual(env[name], credentials[name])
        for name in ("OPERATION_PERMISSIONS_RABBITMQ_URL",
                     "OPERATION_PERMISSIONS_RABBITMQ_USER",
                     "OPERATION_PERMISSIONS_RABBITMQ_PASSWORD",
                     "OPERATION_PERMISSIONS_RABBITMQ_TLS_CA"):
            self.assertEqual(env[name], credentials[name])
        self.assertEqual(env["OPERATION_RABBITMQ_URL"],
                         "amqps://rabbitmq:5671/prometeo-operation-lab")
        self.assertEqual(env["OPERATION_PERMISSIONS_RABBITMQ_URL"],
                         "amqps://rabbitmq:5671/prometeo-operation-lab")
        self.assertEqual(env["OPERATION_PERMISSIONS_RABBITMQ_USER"],
                         "prometeo_operation_service")
        self.assertEqual(env["OPERATION_RABBITMQ_TLS_CA"], "/run/tls-rabbitmq/ca.crt")
        self.assertEqual(env["OPERATION_PERMISSIONS_RABBITMQ_TLS_CA"],
                         "/run/tls-rabbitmq/ca.crt")
        self.assertEqual(operation["depends_on"]["rabbitmq"]["condition"],
                         "service_healthy")
        ca_mounts = [mount for mount in operation["volumes"]
                     if mount["target"] == "/run/tls-rabbitmq/ca.crt"]
        self.assertEqual(len(ca_mounts), 1)
        self.assertTrue(ca_mounts[0]["read_only"])
        self.assertFalse(ca_mounts[0]["bind"]["create_host_path"])
        self.assertFalse(any("private.pem" in mount["source"]
                             for mount in operation["volumes"]))

    def test_realtime_uses_tls_jwt_public_origin_and_own_broker_identity(self):
        realtime = self.config["services"]["realtime"]
        env = realtime["environment"]
        identity = self.config["services"]["identity"]["environment"]
        credentials = dict(line.split("=", 1) for line in
                           (self.output / "rabbitmq/services.env").read_text().splitlines())
        self.assertEqual(env["REALTIME_TLS_CERT_FILE"], "/run/tls/realtime.crt")
        self.assertEqual(env["REALTIME_TLS_KEY_FILE"], "/run/tls/realtime.key")
        self.assertEqual(env["REALTIME_JWT_PUBLIC_KEY_FILE"], "/run/secrets/jwt_public.pem")
        self.assertEqual(env["REALTIME_JWT_KEY_ID"], identity["JWT_KEY_ID"])
        self.assertEqual(env["REALTIME_JWT_ISSUER"], identity["JWT_ISSUER"])
        self.assertEqual(env["REALTIME_PUBLIC_ORIGIN"], "wss://localhost:9443")
        self.assertEqual(env["REALTIME_LISTEN_PORT"], "8443")
        for name in ("REALTIME_RABBITMQ_URL", "REALTIME_RABBITMQ_USER",
                     "REALTIME_RABBITMQ_PASSWORD", "REALTIME_RABBITMQ_TLS_CA",
                     "REALTIME_OPERATION_RABBITMQ_URL",
                     "REALTIME_OPERATION_RABBITMQ_USER",
                     "REALTIME_OPERATION_RABBITMQ_PASSWORD",
                     "REALTIME_OPERATION_RABBITMQ_TLS_CA"):
            self.assertEqual(env[name], credentials[name])
        self.assertEqual(env["REALTIME_RABBITMQ_USER"], "prometeo_p2b_client")
        self.assertEqual(env["REALTIME_RABBITMQ_URL"],
                         "amqps://rabbitmq:5671/prometeo-p2b-lab")
        self.assertEqual(env["REALTIME_OPERATION_RABBITMQ_USER"],
                         "prometeo_operation_realtime")
        self.assertEqual(env["REALTIME_OPERATION_RABBITMQ_URL"],
                         "amqps://rabbitmq:5671/prometeo-operation-lab")
        self.assertEqual(env["REALTIME_OPERATION_RABBITMQ_TLS_CA"],
                         "/run/tls-rabbitmq/ca.crt")
        self.assertNotIn("JWT_PRIVATE_KEY_FILE", env)
        for dependency, condition in (("postgres", "service_healthy"),
                                      ("identity", "service_started"),
                                      ("rabbitmq", "service_healthy")):
            self.assertEqual(realtime["depends_on"][dependency]["condition"], condition)
        mounts = {mount["target"]: mount for mount in realtime["volumes"]}
        self.assertEqual(set(mounts), {"/run/tls", "/run/secrets/jwt_public.pem",
                                       "/run/tls-rabbitmq/ca.crt"})
        self.assertFalse(any("private.pem" in mount["source"]
                             for mount in realtime["volumes"]))

    def test_identity_gets_p2b_broker_configuration(self):
        identity = self.config["services"]["identity"]
        env = identity["environment"]
        credentials = dict(line.split("=", 1) for line in
                           (self.output / "rabbitmq/services.env").read_text().splitlines())
        for name in ("IDENTITY_RABBITMQ_URL", "IDENTITY_RABBITMQ_USER",
                     "IDENTITY_RABBITMQ_PASSWORD", "IDENTITY_RABBITMQ_TLS_CA"):
            self.assertEqual(env[name], credentials[name])
        self.assertEqual(env["IDENTITY_RABBITMQ_USER"], "prometeo_p2b_worker")
        self.assertEqual(env["IDENTITY_RABBITMQ_TLS_CA"], "/run/tls-rabbitmq/ca.crt")
        self.assertEqual(identity["depends_on"]["rabbitmq"]["condition"],
                         "service_healthy")

    def test_compose_renders_without_optional_integration_credentials(self):
        credentials = self.output / "rabbitmq/services.env"
        original = credentials.read_bytes()
        try:
            credentials.unlink()
            result = subprocess.run([
                "docker", "compose", "--env-file", str(self.output / "dev.env"),
                "--profile", "realtime", "config", "--format", "json",
            ], cwd=ROOT, env=self.environment, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            rendered = json.loads(result.stdout)
            catalog_env = rendered["services"]["catalog"]["environment"]
            operation_env = rendered["services"]["operation"]["environment"]
            realtime_env = rendered["services"]["realtime"]["environment"]
            for name in ("CATALOG_RABBITMQ_URL", "CATALOG_RABBITMQ_USER",
                         "CATALOG_RABBITMQ_PASSWORD", "CATALOG_RABBITMQ_TLS_CA"):
                self.assertNotIn(name, catalog_env)
            for name in ("OPERATION_RABBITMQ_URL", "OPERATION_RABBITMQ_USER",
                         "OPERATION_RABBITMQ_PASSWORD", "OPERATION_RABBITMQ_TLS_CA",
                         "OPERATION_PERMISSIONS_RABBITMQ_URL",
                         "OPERATION_PERMISSIONS_RABBITMQ_USER",
                         "OPERATION_PERMISSIONS_RABBITMQ_PASSWORD",
                         "OPERATION_PERMISSIONS_RABBITMQ_TLS_CA"):
                self.assertNotIn(name, operation_env)
            for name in ("REALTIME_RABBITMQ_URL", "REALTIME_RABBITMQ_USER",
                         "REALTIME_RABBITMQ_PASSWORD", "REALTIME_RABBITMQ_TLS_CA",
                         "REALTIME_OPERATION_RABBITMQ_URL",
                         "REALTIME_OPERATION_RABBITMQ_USER",
                         "REALTIME_OPERATION_RABBITMQ_PASSWORD",
                         "REALTIME_OPERATION_RABBITMQ_TLS_CA"):
                self.assertNotIn(name, realtime_env)
        finally:
            credentials.write_bytes(original)
            credentials.chmod(0o600)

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

    def test_mongo_uses_named_volume_no_ports_and_healthcheck(self):
        mongo = self.config["services"]["mongo"]
        self.assertEqual(mongo["image"], "mongo:8.0")
        self.assertNotIn("ports", mongo)
        self.assertNotIn("expose", mongo)
        volume = [mount for mount in mongo["volumes"] if mount["type"] == "volume"]
        self.assertEqual([(mount["source"], mount["target"]) for mount in volume],
                         [("reports_data", "/data/db")])
        self.assertEqual(self.config["volumes"]["reports_data"]["name"],
                         "prometeologin_reports_data")
        env = mongo["environment"]
        credentials = dict(line.split("=", 1) for line in
                           (self.output / "rabbitmq/services.env").read_text().splitlines())
        for name in ("REPORTS_MONGO_ROOT_USER", "REPORTS_MONGO_ROOT_PASSWORD",
                     "REPORTS_MONGO_USER", "REPORTS_MONGO_PASSWORD",
                     "REPORTS_MONGO_DATABASE", "REPORTS_MONGO_URL"):
            self.assertEqual(env[name], credentials[name])
        self.assertEqual(env["MONGO_INITDB_DATABASE"], "prometeo_reports")
        self.assertEqual(mongo["healthcheck"]["test"][0], "CMD-SHELL")
        self.assertIn("REPORTS_MONGO_USER", mongo["healthcheck"]["test"][1])
        self.assertIn("REPORTS_MONGO_PASSWORD", mongo["healthcheck"]["test"][1])
        self.assertNotIn("mongo-data", json.dumps(self.config))

    def test_reports_uses_mongo_and_rabbitmq_with_tls_and_jwt(self):
        reports = self.config["services"]["reports"]
        env = reports["environment"]
        identity = self.config["services"]["identity"]["environment"]
        credentials = dict(line.split("=", 1) for line in
                           (self.output / "rabbitmq/services.env").read_text().splitlines())
        self.assertEqual(env["REPORTS_TLS_CERT_FILE"], "/run/tls/reports.crt")
        self.assertEqual(env["REPORTS_TLS_KEY_FILE"], "/run/tls/reports.key")
        self.assertEqual(env["JWT_PUBLIC_KEY_FILE"], "/run/secrets/jwt_public.pem")
        self.assertEqual(env["JWT_KEY_ID"], identity["JWT_KEY_ID"])
        self.assertEqual(env["JWT_ISSUER"], identity["JWT_ISSUER"])
        self.assertEqual(env["PUBLIC_API_ORIGIN"], identity["PUBLIC_API_ORIGIN"])
        for name in ("REPORTS_MONGO_URL", "REPORTS_MONGO_DATABASE",
                     "REPORTS_MONGO_USER", "REPORTS_MONGO_PASSWORD",
                     "REPORTS_MONGO_ROOT_USER", "REPORTS_MONGO_ROOT_PASSWORD",
                     "REPORTS_RABBITMQ_URL", "REPORTS_RABBITMQ_USER",
                     "REPORTS_RABBITMQ_PASSWORD", "REPORTS_RABBITMQ_TLS_CA"):
            self.assertEqual(env[name], credentials[name])
        self.assertEqual(env["REPORTS_RABBITMQ_USER"], "prometeo_reports_consumer")
        self.assertEqual(env["REPORTS_RABBITMQ_URL"],
                         "amqps://rabbitmq:5671/prometeo-operation-lab")
        self.assertEqual(env["REPORTS_RABBITMQ_TLS_CA"],
                         "/run/tls-rabbitmq/ca.crt")
        self.assertEqual(env["REPORTS_MONGO_DATABASE"], "prometeo_reports")
        self.assertEqual(set(reports["depends_on"]), {"mongo", "rabbitmq"})
        for dependency in ("mongo", "rabbitmq"):
            self.assertEqual(reports["depends_on"][dependency]["condition"],
                             "service_healthy")
        mounts = {mount["target"]: mount for mount in reports["volumes"]}
        self.assertEqual(set(mounts), {"/run/tls", "/run/secrets/jwt_public.pem",
                                       "/run/tls-rabbitmq/ca.crt"})
        self.assertFalse(any("private.pem" in mount["source"]
                             for mount in reports["volumes"]))
        self.assertEqual(self.config["services"]["gateway"]["depends_on"]["reports"]
                         ["condition"], "service_started")

    def test_rabbitmq_publishes_no_port_and_is_pinned_by_digest(self):
        rabbitmq = self.config["services"]["rabbitmq"]
        self.assertEqual(rabbitmq["image"], RABBITMQ_IMAGE)
        self.assertNotIn("ports", rabbitmq)
        self.assertNotIn("expose", rabbitmq)
        rendered = json.dumps(self.config)
        self.assertNotIn("15672", rendered)
        self.assertNotIn("rabbitmq_management", rendered)

    def test_segmentation_limits_network_membership_to_required_flows(self):
        internal = {"private_api", "database", "analytics", "messaging", "wss_messaging"}
        edge = {"https_edge", "wss_edge"}
        networks = self.config["networks"]
        self.assertEqual(set(networks), internal | edge)
        self.assertEqual({name for name, config in networks.items()
                          if config.get("internal")}, internal)
        expected = {
            "gateway": {"https_edge", "private_api"},
            "identity": {"private_api", "database", "messaging"},
            "catalog": {"private_api", "database", "messaging"},
            "operation": {"private_api", "database", "messaging"},
            "reports": {"private_api", "analytics", "messaging"},
            "postgres": {"database"},
            "mongo": {"analytics"},
            "rabbitmq": {"messaging", "wss_messaging"},
            "realtime": {"wss_edge", "wss_messaging"},
        }
        for name, memberships in expected.items():
            with self.subTest(service=name):
                self.assertEqual(set(self.config["services"][name]["networks"]),
                                 memberships)

    def test_reports_cold_spare_is_inactive_and_mirrors_reports(self):
        # Sin el perfil cold-spare el repuesto ni siquiera se renderiza.
        self.assertNotIn("reports-spare", self.config["services"])
        rendered = subprocess.run([
            "docker", "compose", "--env-file", str(self.output / "dev.env"),
            "--profile", "realtime", "--profile", "cold-spare",
            "config", "--format", "json",
        ], cwd=ROOT, env=self.environment, check=True, capture_output=True, text=True)
        services = json.loads(rendered.stdout)["services"]
        spare, active = services["reports-spare"], services["reports"]
        self.assertEqual(spare["profiles"], ["cold-spare"])
        self.assertFalse(spare.get("ports"))
        self.assertNotIn("restart", spare)
        self.assertNotIn("restart", active)
        self.assertEqual(spare["build"]["context"], active["build"]["context"])
        self.assertEqual(spare["environment"], active["environment"])
        self.assertEqual(spare["volumes"], active["volumes"])
        self.assertEqual(spare["user"], active["user"])
        self.assertEqual(set(spare["networks"]), set(active["networks"]))
        for network, settings in spare["networks"].items():
            with self.subTest(network=network):
                self.assertEqual(settings["aliases"], ["reports"])

    def test_rabbitmq_uses_dedicated_named_volume(self):
        volume = self.config["volumes"]["rabbitmq_data"]
        self.assertEqual(volume["name"], "prometeologin_rabbitmq_data")
        rabbitmq = self.config["services"]["rabbitmq"]
        data = [mount for mount in rabbitmq["volumes"] if mount["type"] == "volume"]
        self.assertEqual(
            [(mount["source"], mount["target"]) for mount in data],
            [("rabbitmq_data", "/var/lib/rabbitmq")])
        for name, service in self.config["services"].items():
            if name != "rabbitmq":
                self.assertFalse(any(mount.get("source") == "rabbitmq_data"
                                     for mount in service.get("volumes", [])))

    def test_rabbitmq_config_binds_are_read_only(self):
        rabbitmq = self.config["services"]["rabbitmq"]
        mounts = {mount["target"]: mount for mount in rabbitmq["volumes"]}
        expected = {
            "/etc/rabbitmq/rabbitmq.conf": RABBITMQ_DIR / "rabbitmq.conf",
            "/etc/rabbitmq/definitions.json": RABBITMQ_DIR / "definitions.json",
            "/etc/rabbitmq/enabled_plugins": ENABLED_PLUGINS,
        }
        for target, source in expected.items():
            mount = mounts[target]
            self.assertEqual(mount["type"], "bind")
            self.assertTrue(mount["read_only"])
            self.assertFalse(mount.get("bind", {}).get("create_host_path", False))
            self.assertEqual(resolve(mount["source"]), resolve(source))
        self.assertNotIn("/run/tls/rabbitmq", mounts)
        self.assertNotIn("RABBITMQ_ENABLED_PLUGINS", rabbitmq.get("environment") or {})

    def test_rabbitmq_tls_directory_is_a_read_only_bind(self):
        rabbitmq = self.config["services"]["rabbitmq"]
        mounts = {mount["target"]: mount for mount in rabbitmq["volumes"]}
        mount = mounts["/run/tls-in"]
        self.assertEqual(mount["type"], "bind")
        self.assertTrue(mount["read_only"])
        self.assertFalse(mount.get("bind", {}).get("create_host_path", False))
        self.assertEqual(resolve(mount["source"]),
                         resolve(self.output / "tls" / "rabbitmq"))
        self.assertNotIn("secrets", rabbitmq)
        self.assertNotIn("secrets", self.config)

    def test_rabbitmq_runs_versioned_entrypoint_wrapper(self):
        rabbitmq = self.config["services"]["rabbitmq"]
        self.assertEqual(rabbitmq["entrypoint"], [ENTRYPOINT_TARGET])
        mounts = {mount["target"]: mount for mount in rabbitmq["volumes"]}
        mount = mounts[ENTRYPOINT_TARGET]
        self.assertEqual(mount["type"], "bind")
        self.assertTrue(mount["read_only"])
        self.assertFalse(mount.get("bind", {}).get("create_host_path", False))
        self.assertEqual(resolve(mount["source"]), resolve(ENTRYPOINT_SCRIPT))
        self.assertEqual(stat.S_IMODE(ENTRYPOINT_SCRIPT.stat().st_mode) & 0o777, 0o755)

    def test_rabbitmq_never_mounts_the_prepared_tls_directory_in_place(self):
        tls_root = resolve(self.output / "tls" / "rabbitmq")
        for service in self.config["services"].values():
            for mount in service.get("volumes", []):
                self.assertNotEqual(mount["target"], "/run/tls/rabbitmq")
                self.assertFalse(resolve(mount["source"]).is_relative_to(tls_root)
                                 and mount["target"] != "/run/tls-in")

    def test_rabbitmq_healthcheck_and_restart_match_stack(self):
        rabbitmq = self.config["services"]["rabbitmq"]
        healthcheck = rabbitmq["healthcheck"]
        self.assertEqual(
            healthcheck["test"], ["CMD", "rabbitmq-diagnostics", "-q", "ping"])
        self.assertGreaterEqual(parse_duration(healthcheck["start_period"]), 30)
        self.assertLessEqual(parse_duration(healthcheck["start_period"]), 120)
        self.assertGreaterEqual(parse_duration(healthcheck["interval"]), 5)
        self.assertGreaterEqual(int(healthcheck["retries"]), 3)
        self.assertEqual(rabbitmq.get("restart"),
                         self.config["services"]["postgres"].get("restart"))


class RabbitmqFilesTests(unittest.TestCase):
    """Comprobaciones de configuración que no necesitan Docker ni contenedores."""

    def setUp(self):
        self.conf_text = (RABBITMQ_DIR / "rabbitmq.conf").read_text()
        self.conf = {}
        for line in self.conf_text.splitlines():
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            key, value = line.split("=", 1)
            self.conf[key.strip()] = value.strip()
        self.definitions_text = (RABBITMQ_DIR / "definitions.json").read_text()
        self.definitions = json.loads(self.definitions_text)

    def assert_sorted_keys(self, value, path="$"):
        if isinstance(value, dict):
            self.assertEqual(list(value), sorted(value), f"claves desordenadas en {path}")
            for key, item in value.items():
                self.assert_sorted_keys(item, f"{path}.{key}")
        elif isinstance(value, list):
            for index, item in enumerate(value):
                self.assert_sorted_keys(item, f"{path}[{index}]")

    def test_single_tls_listener_and_no_plaintext_tcp(self):
        self.assertEqual(self.conf["listeners.ssl.default"], "5671")
        self.assertEqual(self.conf["listeners.tcp"].lower(), "none")
        self.assertNotIn("listeners.tcp.default", self.conf)
        self.assertEqual(self.conf["ssl_options.certfile"],
                         "/run/tls/rabbitmq/rabbitmq.crt")
        self.assertEqual(self.conf["ssl_options.keyfile"],
                         "/run/tls/rabbitmq/rabbitmq.key")
        self.assertEqual(self.conf["ssl_options.cacertfile"],
                         "/run/tls/rabbitmq/ca.crt")

    def test_tls_versions_and_no_client_certificate_required(self):
        versions = {value.lower() for key, value in self.conf.items()
                    if key.startswith("ssl_options.versions.")}
        self.assertEqual(versions, {"tlsv1.2", "tlsv1.3"})
        self.assertEqual(self.conf["ssl_options.verify"], "verify_none")
        self.assertIn(self.conf["ssl_options.fail_if_no_peer_cert"].lower(),
                      {"false", "0"})

    def test_definitions_are_imported_from_the_local_filesystem(self):
        self.assertEqual(self.conf["definitions.import_backend"], "local_filesystem")
        self.assertEqual(self.conf["definitions.local.path"],
                         "/etc/rabbitmq/definitions.json")

    def test_no_management_or_resource_limits(self):
        self.assertFalse([key for key in self.conf if key.startswith("management.")])
        self.assertNotIn("prefetch", self.conf_text)
        self.assertNotIn("channel_max", self.conf_text)
        self.assertNotIn("vm_memory_high_watermark", self.conf_text)
        self.assertNotIn("disk_free_limit", self.conf_text)

    def test_no_plugins_are_enabled(self):
        self.assertEqual(ENABLED_PLUGINS.read_bytes(), b"[].\n")
        enabled = ENABLED_PLUGINS.read_text()
        for plugin in ("rabbitmq_management", "rabbitmq_prometheus",
                       "management_agent", "web_dispatch"):
            self.assertNotIn(plugin, enabled)

    def test_entrypoint_wrapper_prepares_a_private_tls_copy(self):
        script = ENTRYPOINT_SCRIPT.read_text()
        self.assertEqual(stat.S_IMODE(ENTRYPOINT_SCRIPT.stat().st_mode) & 0o777, 0o755)
        subprocess.run(["sh", "-n", str(ENTRYPOINT_SCRIPT)], check=True)
        for value in ("/run/tls-in", "/run/tls/rabbitmq", "chown 999:999",
                      "chmod 0400", "chmod 0444",
                      "exec /usr/local/bin/docker-entrypoint.sh rabbitmq-server"):
            self.assertIn(value, script)
        for command in ("curl", "wget", "http://", "https://", "apt-get",
                        "git clone", "pip install"):
            self.assertNotIn(command, script)

    def test_definitions_are_valid_sorted_json(self):
        self.assert_sorted_keys(self.definitions)
        self.assertEqual(self.definitions["rabbit_version"], "4.4.1")
        self.assertEqual(self.definitions["vhosts"], [{"name": RABBITMQ_VHOST}])

    def test_definitions_declare_only_the_lab_topology(self):
        exchanges = {
            item["name"]: (item["type"], item["durable"])
            for item in self.definitions["exchanges"]}
        self.assertEqual(exchanges, {
            "prometeo.p1.lab.topic": ("topic", True),
            "prometeo.p1.lab.rpc.request": ("direct", True),
            "prometeo.p1.lab.rpc.reply": ("direct", True),
        })
        queues = {
            item["name"]: (item["durable"], item["arguments"].get("x-queue-type"))
            for item in self.definitions["queues"]}
        self.assertEqual(queues, {
            "prometeo.p1.lab.smoke": (True, "classic"),
            "prometeo.p1.lab.rpc.request.q": (True, "classic"),
            "prometeo.p1.lab.rpc.reply.q": (True, "classic"),
        })
        bindings = {
            (item["source"], item["destination"], item["destination_type"],
             item["routing_key"])
            for item in self.definitions["bindings"]}
        self.assertEqual(bindings, {
            ("prometeo.p1.lab.topic", "prometeo.p1.lab.smoke", "queue", "p1.smoke"),
            ("prometeo.p1.lab.rpc.request", "prometeo.p1.lab.rpc.request.q",
             "queue", "p1.rpc.request"),
            ("prometeo.p1.lab.rpc.reply", "prometeo.p1.lab.rpc.reply.q",
             "queue", "p1.rpc.reply"),
        })
        self.assertTrue(all(item["vhost"] == RABBITMQ_VHOST
                            for section in ("exchanges", "queues", "bindings")
                            for item in self.definitions[section]))

    def test_definitions_have_no_users_policies_or_message_controls(self):
        for section in ("users", "permissions", "topic_permissions",
                        "parameters", "global_parameters", "policies"):
            self.assertEqual(self.definitions[section], [], section)
        for forbidden in ("guest", "password", "x-dead-letter", "x-message-ttl",
                          "x-expires", "quorum", "ha-mode", "delivery-limit"):
            self.assertNotIn(forbidden, self.definitions_text.lower(), forbidden)



@unittest.skipUnless(shutil.which("docker"), "requiere docker compose")
class LanComposeTests(unittest.TestCase):
    """Un host no loopback expone WSS y deriva el origen público del mismo DNS."""

    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory(dir="/tmp/opencode")
        cls.output = Path(cls.temp.name) / "dev lan"
        subprocess.run([
            "python3", "-B", str(SCRIPT), "--host", "prometeo.example",
            "--host", "192.0.2.24", "--output-dir", str(cls.output),
        ], check=True, capture_output=True)
        cls.environment = os.environ.copy()
        for name in cls.environment.copy():
            if name.startswith(("PROMETEO_", "POSTGRES_", "PUBLIC_", "JWT_", "DPOP_", "COMPOSE_")):
                del cls.environment[name]
        rendered = subprocess.run([
            "docker", "compose", "--env-file", str(cls.output / "dev.env"),
            "--profile", "realtime", "config", "--format", "json",
        ], cwd=ROOT, env=cls.environment, check=True, capture_output=True, text=True)
        cls.config = json.loads(rendered.stdout)

    @classmethod
    def tearDownClass(cls):
        cls.temp.cleanup()

    def test_gateway_and_realtime_share_the_primary_dns_origin(self):
        identity = self.config["services"]["identity"]["environment"]
        self.assertEqual(identity["PUBLIC_API_ORIGIN"], "https://prometeo.example:8443")
        realtime = self.config["services"]["realtime"]
        self.assertEqual(realtime["environment"]["REALTIME_PUBLIC_ORIGIN"],
                         "wss://prometeo.example:9443")

    def test_realtime_is_reachable_from_the_lan(self):
        published = self.config["services"]["realtime"]["ports"][0]
        self.assertEqual(published["host_ip"], "0.0.0.0")
        self.assertEqual(str(published["published"]), "9443")
        self.assertEqual(published["target"], 8443)

    def test_certificates_cover_the_dns_name_for_wss_and_gateway(self):
        for service, folder in (("gateway", "gateway"), ("realtime", "realtime")):
            text = subprocess.check_output([
                "openssl", "x509", "-in",
                str(self.output / "tls" / folder / f"{service}.crt"),
                "-noout", "-text",
            ], text=True)
            self.assertIn("DNS:prometeo.example", text)
            self.assertIn("IP Address:192.0.2.24", text)


if __name__ == "__main__":
    unittest.main()
