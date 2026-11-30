"""Provisión P2b con transporte falso; nunca conecta a Docker ni a un broker."""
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
import provision_identity_amqp as provision
from test_provision_rabbitmq import FakeBroker, fail, ok


CLIENT, WORKER = "prometeo_p2b_client", "prometeo_p2b_worker"
SECRETS = {CLIENT: "a" * 32, WORKER: "b" * 32}
CREDENTIALS = (
    f"PROMETEO_P2B_CLIENT_USER={CLIENT}\n"
    f"PROMETEO_P2B_CLIENT_PASSWORD={SECRETS[CLIENT]}\n"
    f"PROMETEO_P2B_WORKER_USER={WORKER}\n"
    f"PROMETEO_P2B_WORKER_PASSWORD={SECRETS[WORKER]}\n"
)


class IdentityBroker(FakeBroker):
    def __init__(self):
        super().__init__(vhosts={"prometeo-p1-lab"},
                         users={"guest": "administrator", "prometeo_p1_client": ""})
        self.topology = None

    def run(self, argv, stdin=None):
        if argv[-1] == "ping":
            self.argv.append(argv)
            self.stdin.append(stdin)
            return fail("broker offline", 69) if "ping" in self.fail_on else ok()
        if argv[-1] == "p2b-import":
            self.argv.append(argv)
            self.stdin.append(stdin)
            if "import_definitions" in self.fail_on:
                return fail("import failed")
            self.topology = json.loads(stdin)
            self.vhosts.update(row["name"] for row in self.topology["vhosts"])
            self.mutations.append(("import_definitions",))
            return ok()
        return super().run(argv, stdin)


class ProvisionIdentityTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(dir="/tmp/opencode")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.local = self.root / "local"
        self.local.mkdir()
        (self.local / "dev.env").write_text("COMPOSE_PROJECT_NAME=prometeo-p2b-test\n")
        self.compose = self.root / "compose.yml"
        self.compose.write_text("name: prometeo-p2b-test\nservices: {}\n")
        self.credentials = self.root / "credentials.env"
        self.credentials.write_text(CREDENTIALS)
        self.credentials.chmod(0o600)
        self.broker = IdentityBroker()
        self.base = ["--local-dir", str(self.local), "--compose-file", str(self.compose),
                     "--credentials-file", str(self.credentials)]

    def invoke(self, *extra, runner=None):
        out, err = io.StringIO(), io.StringIO()
        with redirect_stdout(out), redirect_stderr(err):
            code = provision.main([*self.base, *extra], runner=runner or self.broker.run)
        return code, out.getvalue(), err.getvalue()

    def test_apply_converges_and_preserves_p1_and_guest(self):
        code, out, err = self.invoke()
        self.assertEqual((code, err), (0, ""))
        self.assertEqual(self.broker.permissions[provision.VHOST], provision.PERMISSIONS)
        self.assertEqual(self.broker.passwords, SECRETS)
        self.assertEqual(self.broker.users[CLIENT], "")
        self.assertEqual(self.broker.users[WORKER], "")
        self.assertEqual(self.broker.users["guest"], "administrator")
        self.assertIn("prometeo_p1_client", self.broker.users)
        self.assertIn("prometeo-p1-lab", self.broker.vhosts)
        topology = self.broker.topology
        self.broker.mutations.clear()
        self.assertEqual(self.invoke()[0], 0)
        self.assertEqual(self.broker.topology, topology)
        self.assertEqual(self.broker.mutations, [("import_definitions",)])
        self.assertIn("Provisionado", out)

    def test_topology_matches_proposal(self):
        self.assertEqual(self.invoke()[0], 0)
        data = self.broker.topology
        self.assertEqual(data["vhosts"], [{"name": "prometeo-p2b-lab"}])
        self.assertEqual({row["name"]: row["type"] for row in data["exchanges"]}, {
            "prometeo.p2b.session.request": "direct",
            "prometeo.p2b.session.reply": "topic",
            "prometeo.identity.session.events": "topic"})
        self.assertEqual({row["name"] for row in data["queues"]}, {
            "prometeo.p2b.session.request.q", "prometeo.p2b.session.reply.q",
            "prometeo.identity.session.revoked.q"})
        self.assertEqual({(row["source"], row["destination"], row["routing_key"])
                          for row in data["bindings"]}, {
            ("prometeo.p2b.session.request", "prometeo.p2b.session.request.q",
             "prometeo.p2b.session.query"),
            ("prometeo.p2b.session.reply", "prometeo.p2b.session.reply.q",
             "prometeo.p2b.session.#"),
            ("prometeo.identity.session.events", "prometeo.identity.session.revoked.q",
             "prometeo.identity.session.revoked")})
        for row in data["queues"] + data["exchanges"]:
            self.assertTrue(row["durable"])
            self.assertFalse(row["auto_delete"])
            self.assertEqual(row["arguments"], {})
        self.assertEqual(set(data), {"vhosts", "exchanges", "queues", "bindings"})

    def test_acl_are_exact_and_anchored(self):
        expected = {
            CLIENT: ("^$", r"^prometeo\.p2b\.session\.request$",
                     r"^(prometeo\.p2b\.session\.reply\.q|prometeo\.identity\.session\.revoked\.q)$"),
            WORKER: ("^$",
                     r"^(prometeo\.p2b\.session\.(request|reply)|prometeo\.identity\.session\.events)$",
                     r"^prometeo\.p2b\.session\.request\.q$")}
        self.assertEqual(provision.PERMISSIONS, expected)
        for acl in expected.values():
            for regex in acl:
                self.assertIsNone(re.fullmatch(regex, "prometeo.p1.lab.rpc.request"))
                self.assertIsNone(re.fullmatch(regex, "arbitrary"))

    def test_identity_revocation_topology_is_additive(self):
        self.assertEqual(self.invoke()[0], 0)
        data = self.broker.topology
        self.assertEqual({row["name"]: row["vhost"] for row in data["exchanges"]},
                         {"prometeo.p2b.session.request": provision.VHOST,
                          "prometeo.p2b.session.reply": provision.VHOST,
                          "prometeo.identity.session.events": provision.VHOST})
        events = [row for row in data["exchanges"]
                  if row["name"] == "prometeo.identity.session.events"][0]
        self.assertEqual(events["type"], "topic")
        self.assertTrue(events["durable"])
        self.assertFalse(events["auto_delete"])
        self.assertFalse(events["internal"])
        self.assertEqual(events["arguments"], {})
        revoked = [row for row in data["queues"]
                   if row["name"] == "prometeo.identity.session.revoked.q"][0]
        self.assertTrue(revoked["durable"])
        self.assertFalse(revoked["auto_delete"])
        self.assertEqual(revoked["arguments"], {})
        bindings = [row for row in data["bindings"]
                    if row["source"] == "prometeo.identity.session.events"]
        self.assertEqual(len(bindings), 1)
        self.assertEqual(bindings[0]["destination"], "prometeo.identity.session.revoked.q")
        self.assertEqual(bindings[0]["destination_type"], "queue")
        self.assertEqual(bindings[0]["routing_key"], "prometeo.identity.session.revoked")
        self.assertEqual(bindings[0]["vhost"], provision.VHOST)
        self.assertEqual([row["name"] for row in data["vhosts"]], [provision.VHOST])
        self.assertFalse({"users", "permissions"} & set(data))

    def test_worker_may_only_write_the_revocation_exchange(self):
        write = provision.PERMISSIONS[WORKER][1]
        for allowed in ("prometeo.p2b.session.request", "prometeo.p2b.session.reply",
                        "prometeo.identity.session.events"):
            self.assertIsNotNone(re.fullmatch(write, allowed), allowed)
        for denied in ("prometeo.identity.session.revoked",
                       "prometeo.identity.session.events.extra",
                       "prometeo.identity.session.revoked.q",
                       "prometeo.p2b.session.request.q",
                       "prometeo.p1.lab.topic"):
            self.assertIsNone(re.fullmatch(write, denied), denied)

    def test_realtime_may_only_read_the_preprovisioned_revocation_queue(self):
        read = provision.PERMISSIONS[CLIENT][2]
        for allowed in ("prometeo.p2b.session.reply.q",
                        "prometeo.identity.session.revoked.q"):
            self.assertIsNotNone(re.fullmatch(read, allowed), allowed)
        for denied in ("prometeo.identity.session.revoked",
                       "prometeo.identity.session.revoked.q.test.abc",
                       "prometeo.identity.session.events",
                       "prometeo.p2b.session.request",
                       "prometeo.p1.lab.smoke"):
            self.assertIsNone(re.fullmatch(read, denied), denied)
        self.assertIsNone(re.fullmatch(provision.PERMISSIONS[CLIENT][1],
                                       "prometeo.identity.session.events"))

    def test_existing_p2b_topology_is_preserved(self):
        self.assertEqual(self.invoke()[0], 0)
        data = self.broker.topology
        request = [row for row in data["exchanges"]
                   if row["name"] == "prometeo.p2b.session.request"][0]
        reply = [row for row in data["exchanges"]
                 if row["name"] == "prometeo.p2b.session.reply"][0]
        self.assertEqual((request["type"], reply["type"]), ("direct", "topic"))
        self.assertEqual({row["name"] for row in data["queues"]
                          if row["name"].startswith("prometeo.p2b.")}, {
            "prometeo.p2b.session.request.q", "prometeo.p2b.session.reply.q"})
        self.assertEqual(provision.PERMISSIONS[WORKER][2],
                         r"^prometeo\.p2b\.session\.request\.q$")
        self.assertEqual(provision.PERMISSIONS[CLIENT][1],
                         r"^prometeo\.p2b\.session\.request$")

    def test_dry_run_is_offline_and_never_authenticates(self):
        def forbidden(*args):
            self.fail("dry-run no debe llamar al broker")
        code, out, err = self.invoke("--dry-run", runner=forbidden)
        self.assertEqual((code, err), (0, ""))
        for name in (provision.VHOST, CLIENT, WORKER, "prometeo.p2b.session.query",
                     "prometeo.identity.session.events",
                     "prometeo.identity.session.revoked.q",
                     "prometeo.identity.session.revoked"):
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
            (CREDENTIALS.replace(WORKER, CLIENT), 0o600),
            (CREDENTIALS.replace(SECRETS[WORKER], SECRETS[CLIENT]), 0o600),
            (CREDENTIALS.replace(SECRETS[CLIENT], "bad"), 0o600),
            (CREDENTIALS + "OTHER=value\n", 0o600),
            (CREDENTIALS.splitlines()[0] + "\n", 0o600)]
        for text, mode in invalid:
            with self.subTest(text=text[:25], mode=mode):
                self.credentials.write_text(text)
                self.credentials.chmod(mode)
                self.assertEqual(self.invoke()[0], 2)
                self.assertEqual(self.broker.argv, [])
        self.credentials.unlink()
        self.assertEqual(self.invoke()[0], 2)

    def test_existing_tags_password_and_acl_converge(self):
        self.broker.users[CLIENT] = "administrator"
        self.broker.passwords[CLIENT] = "f" * 32
        self.assertEqual(self.invoke()[0], 0)
        self.assertEqual(self.broker.users[CLIENT], "")
        self.assertEqual(self.broker.passwords, SECRETS)
        self.assertEqual(self.broker.permissions[provision.VHOST], provision.PERMISSIONS)

    def test_broker_failure_stops_before_password_changes(self):
        self.broker.fail_on["ping"] = (69, "offline")
        code, _, err = self.invoke()
        self.assertEqual(code, 4)
        self.assertIn("Broker", err)
        self.assertEqual(self.broker.mutations, [])

    def test_auth_transport_failure_is_not_a_password_mismatch(self):
        self.broker.users[CLIENT] = ""
        self.broker.fail_on["authenticate_user"] = (69, "node down")
        self.assertEqual(self.invoke()[0], 4)
        self.assertNotIn("change_password", [m[0] for m in self.broker.mutations])

    def test_node_disappears_during_auth_no_password_change(self):
        self.broker.users[CLIENT] = ""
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
        self.broker.fail_on["add_user"] = (1, f"bad {SECRETS[CLIENT]}")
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


if __name__ == "__main__":
    unittest.main()
