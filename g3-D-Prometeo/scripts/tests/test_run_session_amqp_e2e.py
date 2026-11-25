"""Brokerless safety/contract tests; these do not constitute real acceptance."""
import json
from pathlib import Path
import unittest

import run_session_amqp_e2e as harness


class HarnessTests(unittest.TestCase):
    def test_owned_names_only(self):
        prefix = "session-amqp-e2e-a0123456789b"
        harness.guard_target(prefix, prefix + "-identity")
        for target in ("identity", "prometeo-p1-8765f99a7a-rabbitmq-1",
                       prefix + "-identity-extra", prefix + "-postgres;id"):
            with self.subTest(target=target), self.assertRaises(ValueError):
                harness.guard_target(prefix, target)
        with self.assertRaises(ValueError):
            harness.guard_target("prometeologin", "prometeologin-identity")

    def test_private_fixture_path_only(self):
        harness.guard_folder(Path("/tmp/opencode/session-amqp-e2e-abc"))
        for path in ("/tmp/other", "/tmp/opencode/../shared",
                     "/tmp/opencode/session-amqp-e2e-abc/nested"):
            with self.subTest(path=path), self.assertRaises(ValueError):
                harness.guard_folder(Path(path))

    def test_reply_status_and_both_correlations(self):
        reply = {"status": "INVALID_SESSION", "correlation_id": "rpc-1"}
        self.assertEqual(harness.validate_reply(json.dumps(reply), "rpc-1", "rpc-1"),
                         reply)
        for body, prop in ((reply, "wrong"), ({**reply, "correlation_id": "other"}, "rpc-1"),
                           ({**reply, "status": "UNKNOWN"}, "rpc-1"),
                           ({**reply, "user_id": 1}, "rpc-1")):
            with self.assertRaises(ValueError):
                harness.validate_reply(json.dumps(body), prop, "rpc-1")

    def test_active_shape_requires_identity_and_expiry(self):
        reply = {"status": "ACTIVE", "correlation_id": "r", "user_id": 1,
                 "username": "admin", "client": "admin", "expires_at": 123}
        self.assertEqual(harness.validate_reply(json.dumps(reply), "r", "r"), reply)
        for key in reply:
            broken = dict(reply)
            del broken[key]
            with self.subTest(key=key), self.assertRaises(ValueError):
                harness.validate_reply(json.dumps(broken), "r", "r")

    def test_malformed_reply_is_not_availability(self):
        for body in ("[]", "null", "{", '{"status":"ACTIVE","status":"UNAVAILABLE"}'):
            with self.subTest(body=body), self.assertRaises(ValueError):
                harness.validate_reply(body, "r", "r")

    def test_unavailability_never_authorizes_or_blames_password(self):
        for reason in ("identity_timeout", "broker_unavailable"):
            result = harness.closed_result(reason)
            self.assertFalse(result["authorized"])
            self.assertEqual(result["error"], "TEMPORARY_CONNECTION_ERROR")
            self.assertEqual(result["reason"], reason)

    def test_deadline_guard(self):
        harness.check_deadline(0.1, 8)
        for elapsed in (8.01, 100):
            with self.assertRaises(AssertionError):
                harness.check_deadline(elapsed, 8)

    def test_explicit_subnets_exclude_docker_and_host_routes(self):
        result = harness.isolated_subnets(["default", "10.231.0.0/24", "172.18.0.0/16"])
        self.assertEqual(result["api"], "10.231.1.0/28")
        self.assertEqual(len(set(result.values())), 3)
        with self.assertRaises(ValueError):
            harness.isolated_subnets(["10.0.0.0/8"])

    def test_existing_namespace_is_never_adopted(self):
        prefix = "session-amqp-e2e-a0123456789b"
        harness.require_fresh(prefix, {"unrelated"})
        for role in ("identity", "data", "messaging"):
            with self.subTest(role=role), self.assertRaises(ValueError):
                harness.require_fresh(prefix, {prefix + "-" + role})


if __name__ == "__main__":
    unittest.main()
