"""Provisión de eventos de operación con transporte falso; nunca conecta a Docker."""
from contextlib import redirect_stderr, redirect_stdout
import io
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import provision_operation_amqp as provision
from test_provision_rabbitmq import FakeBroker, fail, ok


PUBLISHER, CONSUMER = "prometeo_operation_publisher", "prometeo_operation_events"
SERVICE, REALTIME = "prometeo_operation_service", "prometeo_operation_realtime"
CATALOG_PUBLISHER = "prometeo_catalog_publisher"
CATALOG_CONSUMER = "prometeo_operation_catalog"
REPORTS_CONSUMER = "prometeo_reports_consumer"
SECRETS = {PUBLISHER: "a" * 32, CONSUMER: "b" * 32,
           SERVICE: "c" * 32, REALTIME: "d" * 32,
           CATALOG_PUBLISHER: "e" * 32, CATALOG_CONSUMER: "f" * 32,
           REPORTS_CONSUMER: "1" * 32}
CREDENTIALS = (
    f"PROMETEO_OPERATION_PUBLISHER_USER={PUBLISHER}\n"
    f"PROMETEO_OPERATION_PUBLISHER_PASSWORD={SECRETS[PUBLISHER]}\n"
    f"PROMETEO_OPERATION_CONSUMER_USER={CONSUMER}\n"
    f"PROMETEO_OPERATION_CONSUMER_PASSWORD={SECRETS[CONSUMER]}\n"
    f"PROMETEO_OPERATION_SERVICE_USER={SERVICE}\n"
    f"PROMETEO_OPERATION_SERVICE_PASSWORD={SECRETS[SERVICE]}\n"
    f"PROMETEO_OPERATION_REALTIME_USER={REALTIME}\n"
    f"PROMETEO_OPERATION_REALTIME_PASSWORD={SECRETS[REALTIME]}\n"
    f"PROMETEO_OPERATION_CATALOG_PUBLISHER_USER={CATALOG_PUBLISHER}\n"
    f"PROMETEO_OPERATION_CATALOG_PUBLISHER_PASSWORD={SECRETS[CATALOG_PUBLISHER]}\n"
    f"PROMETEO_OPERATION_CATALOG_CONSUMER_USER={CATALOG_CONSUMER}\n"
    f"PROMETEO_OPERATION_CATALOG_CONSUMER_PASSWORD={SECRETS[CATALOG_CONSUMER]}\n"
    f"PROMETEO_OPERATION_REPORTS_CONSUMER_USER={REPORTS_CONSUMER}\n"
    f"PROMETEO_OPERATION_REPORTS_CONSUMER_PASSWORD={SECRETS[REPORTS_CONSUMER]}\n"
)


class OperationBroker(FakeBroker):
    def __init__(self):
        super().__init__(vhosts={"prometeo-p1-lab", "prometeo-p2b-lab"},
                         users={"guest": "administrator", "prometeo_p1_client": ""})
        self.topology = None

    def run(self, argv, stdin=None):
        if argv[-1] == "ping":
            self.argv.append(argv)
            self.stdin.append(stdin)
            return fail("broker offline", 69) if "ping" in self.fail_on else ok()
        if argv[-1] == "operation-import":
            self.argv.append(argv)
            self.stdin.append(stdin)
            if "import_definitions" in self.fail_on:
                return fail("import failed")
            self.topology = json.loads(stdin)
            self.vhosts.update(row["name"] for row in self.topology["vhosts"])
            self.mutations.append(("import_definitions",))
            return ok()
        return super().run(argv, stdin)


class ProvisionOperationTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(dir="/tmp/opencode")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.local = self.root / "local"
        self.local.mkdir()
        (self.local / "dev.env").write_text("COMPOSE_PROJECT_NAME=prometeo-operation-test\n")
        self.compose = self.root / "compose.yml"
        self.compose.write_text("name: prometeo-operation-test\nservices: {}\n")
        self.credentials = self.root / "credentials.env"
        self.credentials.write_text(CREDENTIALS)
        self.credentials.chmod(0o600)
        self.broker = OperationBroker()
        self.base = ["--local-dir", str(self.local), "--compose-file", str(self.compose),
                     "--credentials-file", str(self.credentials)]

    def invoke(self, *extra, runner=None):
        out, err = io.StringIO(), io.StringIO()
        with redirect_stdout(out), redirect_stderr(err):
            code = provision.main([*self.base, *extra], runner=runner or self.broker.run)
        return code, out.getvalue(), err.getvalue()

    def test_apply_converges_and_preserves_other_resources(self):
        code, out, err = self.invoke()
        self.assertEqual((code, err), (0, ""))
        self.assertEqual(self.broker.permissions[provision.VHOST], provision.PERMISSIONS)
        self.assertEqual(self.broker.passwords, SECRETS)
        self.assertEqual(self.broker.users[PUBLISHER], "")
        self.assertEqual(self.broker.users[CONSUMER], "")
        self.assertEqual(self.broker.users[SERVICE], "")
        self.assertEqual(self.broker.users[REALTIME], "")
        self.assertEqual(self.broker.users[CATALOG_PUBLISHER], "")
        self.assertEqual(self.broker.users[CATALOG_CONSUMER], "")
        self.assertEqual(self.broker.users[REPORTS_CONSUMER], "")
        self.assertEqual(self.broker.users["guest"], "administrator")
        self.assertIn("prometeo_p1_client", self.broker.users)
        self.assertIn("prometeo-p1-lab", self.broker.vhosts)
        self.assertIn("prometeo-p2b-lab", self.broker.vhosts)
        topology = self.broker.topology
        self.broker.mutations.clear()
        self.assertEqual(self.invoke()[0], 0)
        self.assertEqual(self.broker.topology, topology)
        self.assertEqual(self.broker.mutations, [("import_definitions",)])
        self.assertIn("Provisionado", out)

    def test_topology_matches_approved_contract(self):
        self.assertEqual(self.invoke()[0], 0)
        data = self.broker.topology
        self.assertEqual(data["vhosts"], [{"name": "prometeo-operation-lab"}])
        exchanges = {exchange["name"]: exchange for exchange in data["exchanges"]}
        self.assertEqual(set(exchanges), {
            "prometeo.catalog.events",
            "prometeo.operation.events",
            "prometeo.operation.permissions.request",
            "prometeo.operation.permissions.reply"})
        self.assertEqual(exchanges["prometeo.catalog.events"]["type"], "topic")
        self.assertEqual(exchanges["prometeo.operation.events"]["type"], "topic")
        self.assertEqual(exchanges["prometeo.operation.permissions.request"]["type"], "direct")
        self.assertEqual(exchanges["prometeo.operation.permissions.reply"]["type"], "topic")
        for exchange in exchanges.values():
            self.assertTrue(exchange["durable"])
            self.assertFalse(exchange["auto_delete"])
            self.assertFalse(exchange["internal"])
            self.assertEqual(exchange["vhost"], "prometeo-operation-lab")
        queues = {queue["name"]: queue for queue in data["queues"]}
        self.assertEqual(set(queues), {
            "prometeo.operation.catalog.q",
            "prometeo.operation.permissions.request.q",
            "prometeo.operation.permissions.reply.q",
            "prometeo.reports.operation.q"})
        for queue in queues.values():
            self.assertTrue(queue["durable"])
            self.assertFalse(queue["auto_delete"])
            self.assertEqual(queue["vhost"], "prometeo-operation-lab")
        bindings = {(binding["source"], binding["destination"], binding["routing_key"])
                    for binding in data["bindings"]}
        self.assertEqual(bindings, {
            ("prometeo.catalog.events",
             "prometeo.operation.catalog.q",
             "prometeo.catalog.product"),
            ("prometeo.operation.permissions.request",
             "prometeo.operation.permissions.request.q",
             "prometeo.operation.permissions.query"),
            ("prometeo.operation.permissions.reply",
             "prometeo.operation.permissions.reply.q",
             "prometeo.operation.permissions.#"),
            ("prometeo.operation.events",
             "prometeo.reports.operation.q",
             "prometeo.operation.hall.*")})
        for binding in data["bindings"]:
            self.assertEqual(binding["destination_type"], "queue")
            self.assertEqual(binding["vhost"], "prometeo-operation-lab")
        self.assertEqual(set(data), {"vhosts", "exchanges", "queues", "bindings"})

    def test_acl_are_exact_and_anchored(self):
        expected = {
            PUBLISHER: ("^$", r"^prometeo\.operation\.events$", "^$"),
            CONSUMER: (provision.QUEUE_PATTERN, provision.QUEUE_PATTERN,
                       r"^(prometeo\.operation\.events|prometeo\.operation\.realtime\..*)$"),
            SERVICE: ("^$", r"^prometeo\.operation\.permissions\.reply$",
                      r"^prometeo\.operation\.permissions\.request\.q$"),
            REALTIME: (
                provision.QUEUE_PATTERN,
                r"^(prometeo\.operation\.permissions\.request|prometeo\.operation\.realtime\..*)$",
                r"^(prometeo\.operation\.events|prometeo\.operation\.permissions\.reply\.q"
                r"|prometeo\.operation\.realtime\..*)$"),
            CATALOG_PUBLISHER: ("^$", r"^prometeo\.catalog\.events$", "^$"),
            CATALOG_CONSUMER: ("^$", "^$", r"^prometeo\.operation\.catalog\.q$"),
            REPORTS_CONSUMER: ("^$", "^$", r"^prometeo\.reports\.operation\.q$")}
        self.assertEqual(provision.PERMISSIONS, expected)
        for acl in expected.values():
            for regex in acl:
                self.assertIsNone(re.fullmatch(regex, "prometeo.p1.lab.topic"))
                self.assertIsNone(re.fullmatch(regex, "prometeo.p2b.session.request"))
                self.assertIsNone(re.fullmatch(regex, "arbitrary"))
                self.assertIsNone(re.fullmatch(regex, "prometeo.operation.events.other"))
        self.assertIsNotNone(re.fullmatch(provision.QUEUE_PATTERN,
                                          "prometeo.operation.realtime.test.a1"))
        self.assertIsNone(re.fullmatch(provision.QUEUE_PATTERN,
                                       "prometeo.operation.events"))
        self.assertIsNotNone(re.fullmatch(expected[SERVICE][2],
                                          "prometeo.operation.permissions.request.q"))
        self.assertIsNone(re.fullmatch(expected[SERVICE][2],
                                       "prometeo.operation.permissions.reply.q"))
        self.assertIsNotNone(re.fullmatch(expected[REALTIME][2],
                                          "prometeo.operation.permissions.reply.q"))
        self.assertIsNone(re.fullmatch(expected[REALTIME][1],
                                       "prometeo.operation.permissions.reply"))
        self.assertIsNotNone(re.fullmatch(expected[PUBLISHER][1],
                                          "prometeo.operation.events"))
        self.assertIsNotNone(re.fullmatch(expected[CATALOG_PUBLISHER][1],
                                          "prometeo.catalog.events"))
        self.assertIsNone(re.fullmatch(expected[CATALOG_PUBLISHER][1],
                                       "prometeo.operation.events"))
        self.assertIsNotNone(re.fullmatch(expected[CATALOG_CONSUMER][2],
                                          "prometeo.operation.catalog.q"))
        self.assertIsNone(re.fullmatch(expected[CATALOG_CONSUMER][2],
                                       "prometeo.operation.catalog.q.other"))
        # El publicador de catálogo no lee y el consumidor no escribe ni configura.
        self.assertEqual(expected[CATALOG_PUBLISHER][0], "^$")
        self.assertEqual(expected[CATALOG_PUBLISHER][2], "^$")
        self.assertEqual(expected[CATALOG_CONSUMER][0], "^$")
        self.assertEqual(expected[CATALOG_CONSUMER][1], "^$")
        self.assertIsNotNone(re.fullmatch(expected[REPORTS_CONSUMER][2],
                                          "prometeo.reports.operation.q"))
        self.assertIsNone(re.fullmatch(expected[REPORTS_CONSUMER][2],
                                       "prometeo.reports.operation.q.other"))
        self.assertEqual(expected[REPORTS_CONSUMER][0], "^$")
        self.assertEqual(expected[REPORTS_CONSUMER][1], "^$")

    def test_definitions_file_is_durable_and_additive(self):
        data = json.loads(provision.DEFINITIONS.read_text())
        self.assertEqual(data["vhosts"], [{"name": provision.VHOST}])
        self.assertEqual({exchange["name"] for exchange in data["exchanges"]}, {
            provision.EXCHANGE, provision.REQUEST_EXCHANGE, provision.REPLY_EXCHANGE,
            provision.CATALOG_EXCHANGE})
        self.assertEqual({queue["name"] for queue in data["queues"]}, {
            "prometeo.operation.permissions.request.q",
            "prometeo.operation.permissions.reply.q",
            provision.CATALOG_QUEUE, "prometeo.reports.operation.q"})
        self.assertEqual(len(data["bindings"]), 4)
        for resource in data["exchanges"] + data["queues"]:
            self.assertTrue(resource["durable"])
            self.assertFalse(resource["auto_delete"])

    def test_dry_run_is_offline_and_never_authenticates(self):
        def forbidden(*args):
            self.fail("dry-run no debe llamar al broker")
        code, out, err = self.invoke("--dry-run", runner=forbidden)
        self.assertEqual((code, err), (0, ""))
        for name in (provision.VHOST, PUBLISHER, CONSUMER, SERVICE, REALTIME,
                     CATALOG_PUBLISHER, CATALOG_CONSUMER, REPORTS_CONSUMER,
                     provision.EXCHANGE, provision.REQUEST_EXCHANGE,
                     provision.REPLY_EXCHANGE, provision.CATALOG_EXCHANGE,
                     provision.CATALOG_QUEUE):
            self.assertIn(name, out)

    def test_dry_run_executable_exits_zero(self):
        result = subprocess.run(
            [sys.executable, "-B", str(Path(provision.__file__)),
             *self.base, "--dry-run"], capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("dry-run offline", result.stdout)
        for secret in SECRETS.values():
            self.assertNotIn(secret, result.stdout + result.stderr)

    def test_missing_credentials_argument_exits_two(self):
        result = subprocess.run(
            [sys.executable, "-B", str(Path(provision.__file__)), "--dry-run"],
            capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode, 2)

    def test_symlink_credentials_are_rejected(self):
        link = self.root / "linked.env"
        link.symlink_to(self.credentials)
        self.base[-1] = str(link)
        self.assertEqual(self.invoke()[0], 2)
        self.assertEqual(self.broker.argv, [])

    def test_credentials_are_required_secure_and_complete(self):
        invalid = [
            (CREDENTIALS, 0o644),
            (CREDENTIALS.replace(CONSUMER, PUBLISHER), 0o600),
            (CREDENTIALS.replace(SERVICE, PUBLISHER), 0o600),
            (CREDENTIALS.replace(SECRETS[CONSUMER], SECRETS[PUBLISHER]), 0o600),
            (CREDENTIALS.replace(SECRETS[REALTIME], SECRETS[SERVICE]), 0o600),
            (CREDENTIALS.replace(SECRETS[CATALOG_PUBLISHER], SECRETS[PUBLISHER]), 0o600),
            (CREDENTIALS.replace(CATALOG_CONSUMER, PUBLISHER), 0o600),
            (CREDENTIALS.replace(SECRETS[CATALOG_CONSUMER], "bad"), 0o600),
            (CREDENTIALS.replace(SECRETS[PUBLISHER], "bad"), 0o600),
            (CREDENTIALS + "OTHER=value\n", 0o600),
            (CREDENTIALS.splitlines()[0] + "\n", 0o600),
        ]
        for text, mode in invalid:
            with self.subTest(text=text[:25], mode=mode):
                self.credentials.write_text(text)
                self.credentials.chmod(mode)
                self.assertEqual(self.invoke()[0], 2)
                self.assertEqual(self.broker.argv, [])
        self.credentials.unlink()
        self.assertEqual(self.invoke()[0], 2)

    def test_existing_tags_password_and_acl_converge(self):
        self.broker.users[PUBLISHER] = "administrator"
        self.broker.passwords[PUBLISHER] = "f" * 32
        self.assertEqual(self.invoke()[0], 0)
        self.assertEqual(self.broker.users[PUBLISHER], "")
        self.assertEqual(self.broker.passwords, SECRETS)
        self.assertEqual(self.broker.permissions[provision.VHOST], provision.PERMISSIONS)

    def test_broker_failure_stops_before_password_changes(self):
        self.broker.fail_on["ping"] = (69, "offline")
        code, _, err = self.invoke()
        self.assertEqual(code, 4)
        self.assertIn("Broker", err)
        self.assertEqual(self.broker.mutations, [])

    def test_auth_transport_failure_is_not_a_password_mismatch(self):
        self.broker.users[PUBLISHER] = ""
        self.broker.fail_on["authenticate_user"] = (69, "node down")
        self.assertEqual(self.invoke()[0], 4)
        self.assertNotIn("change_password", [m[0] for m in self.broker.mutations])

    def test_node_disappears_during_auth_no_password_change(self):
        self.broker.users[PUBLISHER] = ""
        self.broker.fail_on["authenticate_user"] = (70, "node disappeared")
        runner = self.broker.run
        pings = 0

        def disappear(argv, stdin=None):
            nonlocal pings
            if argv[-1] == "ping":
                pings += 1
                if pings > 1:
                    return fail("offline", 69)
            return runner(argv, stdin)

        self.assertEqual(self.invoke(runner=disappear)[0], 4)
        self.assertNotIn("change_password", [m[0] for m in self.broker.mutations])

    def test_import_failure_is_broker_error(self):
        self.broker.fail_on["import_definitions"] = (1, "failed")
        self.assertEqual(self.invoke()[0], 4)
        self.assertEqual(self.broker.mutations, [])

    def test_secrets_only_in_stdin_not_output_or_argv(self):
        code, out, err = self.invoke()
        self.assertEqual(code, 0)
        args = repr(self.broker.argv)
        for secret in SECRETS.values():
            self.assertNotIn(secret, out + err + args)
            self.assertIn(secret + "\n", self.broker.stdin)

    def test_errors_are_redacted(self):
        self.broker.fail_on["add_user"] = (1, f"bad {SECRETS[PUBLISHER]}")
        code, out, err = self.invoke()
        self.assertEqual(code, 4)
        for secret in SECRETS.values():
            self.assertNotIn(secret, out + err)

    def test_missing_environment_is_config_error(self):
        self.compose.unlink()
        self.assertEqual(self.invoke()[0], 2)

    def test_missing_docker_is_broker_error(self):
        def missing(*args):
            raise FileNotFoundError("docker")
        self.assertEqual(self.invoke(runner=missing)[0], 4)

    def test_does_not_delete_guest_or_rewrite_shared_vhosts(self):
        before = dict(self.broker.permissions.get("prometeo-p1-lab", {}))
        self.assertEqual(self.invoke()[0], 0)
        self.assertIn("guest", self.broker.users)
        self.assertEqual(self.broker.permissions.get("prometeo-p1-lab", {}), before)
        self.assertNotIn("prometeo-p1-lab",
                         " ".join(" ".join(argv) for argv in self.broker.argv))


if __name__ == "__main__":
    unittest.main()
