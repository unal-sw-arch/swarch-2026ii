import errno
import json
import socket
import subprocess
import sys
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from unittest.mock import patch

SECURITY_DIR = Path(__file__).resolve().parent
if str(SECURITY_DIR) not in sys.path:
    sys.path.insert(0, str(SECURITY_DIR))

import verify_network_segmentation as vns  # noqa: E402


class VerifierUnitTests(unittest.TestCase):
    def test_only_balanced_topology_runs_gateway_route_checks(self):
        for profile in ("lab4", "load-balancer"):
            with self.subTest(profile=profile):
                verifier = vns.Verifier(
                    mode="local", target_host="localhost", compose_file="docker-compose.yml",
                    attempts=1, timeout=1, firebase_token=None, source_label=None, profile=profile,
                )
                failed = subprocess.CompletedProcess([], 1, "", "offline")
                with patch.object(vns, "_run_cmd", return_value=failed), patch.object(
                    verifier, "_collect_internal_ip_targets", return_value=[]
                ), patch.object(verifier, "run_gateway_events_route_checks") as checks:
                    verifier.run_cross_network_and_gateway_checks({})
                self.assertEqual(checks.call_count, int(profile == "load-balancer"))
                self.assertEqual(("events-lb", 8080, "http") in verifier.internal_ports,
                                 profile == "load-balancer")
                if profile == "lab4":
                    self.assertEqual(len(verifier.expected_networks), 7)
                    self.assertIn("events", verifier.expected_networks["backend"]["members"])
                    self.assertNotIn("cache", verifier.expected_networks)
                else:
                    self.assertEqual(len(verifier.expected_networks), 9)
                    self.assertTrue(verifier.expected_networks["cache"]["internal"])
                    self.assertEqual(
                        verifier.expected_networks["cache"]["members"],
                        {"redis", "events", "events-replica", "events-worker", "inventory"},
                    )
                    self.assertIn("events-migrate", verifier.expected_networks["data"]["members"])

    def test_parse_args_modes(self):
        local_args = vns.parse_args(["--mode", "local"])
        self.assertEqual(local_args.target_host, "127.0.0.1")

        remote_args = vns.parse_args(["--mode", "remote", "--target-host", "192.168.1.50"])
        self.assertEqual(remote_args.target_host, "192.168.1.50")
        self.assertEqual(remote_args.profile, "load-balancer")
        historical = vns.parse_args(["--mode", "remote", "--target-host", "localhost", "--profile", "lab4"])
        self.assertEqual(historical.profile, "lab4")

        with self.assertRaises(SystemExit):
            vns.parse_args(["--mode", "remote"])

    def test_probe_direct_port_blocks_closed_port_and_flags_open_http(self):
        sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        sock.bind(("127.0.0.1", 0))
        closed_port = sock.getsockname()[1]
        sock.close()

        status, attempts, _ = vns._probe_direct_port(
            "127.0.0.1", closed_port, "tcp", attempts=3, timeout=1.0
        )
        self.assertEqual(status, "PASS")
        self.assertEqual(len(attempts), 3)
        self.assertTrue(all(a["outcome"] == "BLOCKED" and not a["connected"] for a in attempts))

        class Handler401(BaseHTTPRequestHandler):
            def do_GET(self):
                self.send_response(401)
                self.end_headers()

            def log_message(self, format, *args):
                return

        server = HTTPServer(("127.0.0.1", 0), Handler401)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            status_http, attempts_http, summary = vns._probe_direct_port(
                "127.0.0.1", server.server_port, "http", attempts=2, timeout=1.0
            )
            self.assertEqual(status_http, "FAIL")
            self.assertIn("EXPUESTO", summary)
            self.assertTrue(any(a["outcome"] == "CONNECTED" and a["connected"] for a in attempts_http))
        finally:
            server.shutdown()
            server.server_close()

    def test_probe_direct_port_distinguishes_blocked_from_permission_and_dns_errors(self):
        with patch.object(vns.socket, "create_connection", side_effect=PermissionError(errno.EACCES, "denied")):
            status, attempts, summary = vns._probe_direct_port(
                "127.0.0.1", 8001, "http", attempts=2, timeout=1.0
            )
        self.assertEqual(status, "ERROR")
        self.assertIn("ERROR", summary)
        self.assertTrue(all(a["outcome"] == "ERROR" for a in attempts))

        with patch.object(vns.socket, "create_connection", side_effect=socket.gaierror(-2, "dns fail")):
            status_dns, attempts_dns, _ = vns._probe_direct_port(
                "nonexistent.invalid", 8001, "http", attempts=1, timeout=1.0
            )
        self.assertEqual(status_dns, "ERROR")
        self.assertEqual(attempts_dns[0]["outcome"], "ERROR")

        with patch.object(
            vns.socket, "create_connection", side_effect=OSError(errno.ENETUNREACH, "unreachable")
        ):
            status_net, attempts_net, _ = vns._probe_direct_port(
                "172.24.0.2", 5432, "tcp", attempts=2, timeout=1.0
            )
        self.assertEqual(status_net, "PASS")
        self.assertTrue(all(a["outcome"] == "BLOCKED" for a in attempts_net))

    def test_users_egress_blocked_rejects_exec_or_permission_errors(self):
        def make_verifier():
            return vns.Verifier(
                mode="local",
                target_host="127.0.0.1",
                compose_file="docker-compose.yml",
                attempts=1,
                timeout=1.0,
                firebase_token="tok",
                source_label="unit-test",
            )

        # Error de ejecución en docker exec (p. ej., python no existe) -> ERROR, nunca PASS
        v1 = make_verifier()
        with patch.object(
            vns,
            "_run_cmd",
            return_value=subprocess.CompletedProcess([], 127, stdout="", stderr="python: not found"),
        ):
            v1._check_users_no_egress()
        self.assertEqual(v1.results[0].status, "ERROR")

        # PermissionError dentro del contenedor -> ERROR, nunca PASS
        v2 = make_verifier()
        with patch.object(
            vns,
            "_run_cmd",
            return_value=subprocess.CompletedProcess(
                [], 0, stdout=json.dumps({"outcome": "ERROR", "detail": "permission error"}), stderr=""
            ),
        ):
            v2._check_users_no_egress()
        self.assertEqual(v2.results[0].status, "ERROR")

        # Conexión exitosa -> FAIL
        v3 = make_verifier()
        with patch.object(
            vns,
            "_run_cmd",
            return_value=subprocess.CompletedProcess(
                [], 0, stdout=json.dumps({"outcome": "CONNECTED", "detail": "TCP connected"}), stderr=""
            ),
        ):
            v3._check_users_no_egress()
        self.assertEqual(v3.results[0].status, "FAIL")

        # Bloqueo real de red -> PASS
        v4 = make_verifier()
        with patch.object(
            vns,
            "_run_cmd",
            return_value=subprocess.CompletedProcess(
                [], 0, stdout=json.dumps({"outcome": "BLOCKED", "detail": "errno=101"}), stderr=""
            ),
        ):
            v4._check_users_no_egress()
        self.assertEqual(v4.results[0].status, "PASS")

    def test_remote_mode_incomplete_when_token_missing_and_pass_with_token(self):
        secret_token = "SECRET_FIREBASE_TOKEN_SHOULD_NEVER_LEAK"

        def fake_http(url, *, method="GET", headers=None, timeout=5.0):
            headers = headers or {}
            if url.endswith("/users/me/"):
                if headers.get("Authorization") == f"Bearer {secret_token}":
                    return 200, "{}", None
                return 401, "{}", None
            if method == "POST" or url.endswith("/users/"):
                return 401, "{}", None
            return 200, "[]", None

        # Sin token Firebase: las ejecutadas pasan, pero overall DEBE ser INCOMPLETE (exit code 2)
        v_no_tok = vns.Verifier(
            mode="remote",
            target_host="127.0.0.1",
            compose_file="docker-compose.yml",
            attempts=1,
            timeout=0.5,
            firebase_token=None,
            source_label="unit-test",
        )
        with patch.object(vns, "_http_request", side_effect=fake_http):
            v_no_tok.run_authorized_and_auth_checks()
        rep_incomplete = v_no_tok.build_report()
        self.assertTrue(rep_incomplete["summary"]["executed_passed"])
        self.assertFalse(rep_incomplete["summary"]["complete"])
        self.assertEqual(rep_incomplete["summary"]["mandatory_skipped"], 1)
        self.assertEqual(rep_incomplete["summary"]["overall"], "INCOMPLETE")
        self.assertEqual(vns.exit_code_for_report(rep_incomplete), 2)
        summary_incomplete = vns.format_text_summary(rep_incomplete)
        self.assertIn("INCOMPLETE", summary_incomplete)
        self.assertIn("INCOMPLETA", summary_incomplete)

        # Con token Firebase válido: PASS completo y sin filtrar el token
        v_with_tok = vns.Verifier(
            mode="remote",
            target_host="127.0.0.1",
            compose_file="docker-compose.yml",
            attempts=1,
            timeout=0.5,
            firebase_token=secret_token,
            source_label="unit-test",
        )
        with patch.object(vns, "_http_request", side_effect=fake_http):
            v_with_tok.run_authorized_and_auth_checks()
        rep_pass = v_with_tok.build_report()
        self.assertNotIn(secret_token, json.dumps(rep_pass))
        self.assertTrue(rep_pass["summary"]["executed_passed"])
        self.assertTrue(rep_pass["summary"]["complete"])
        self.assertEqual(rep_pass["summary"]["overall"], "PASS")
        self.assertEqual(vns.exit_code_for_report(rep_pass), 0)

        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / "summary.txt"
            p.write_text(vns.format_text_summary(rep_pass), encoding="utf-8")
            self.assertNotIn(secret_token, p.read_text(encoding="utf-8"))

    def test_health_check_and_error_result_invalidate_report(self):
        verifier = vns.Verifier(
            mode="local",
            target_host="127.0.0.1",
            compose_file="docker-compose.yml",
            attempts=1,
            timeout=0.5,
            firebase_token="tok",
            source_label="unit-test",
        )
        topo_ok = {
            "services": {
                svc: {"container": cname, "state": "running", "health": "healthy"}
                for svc, cname in vns.EXPECTED_SERVICES.items()
            }
        }
        verifier.run_health_checks(topo_ok, phase="before")
        self.assertEqual(verifier.results[-1].status, "PASS")

        topo_bad = {
            "services": {
                **topo_ok["services"],
                "db": {"container": "undesparche_db", "state": "running", "health": "unhealthy"},
            }
        }
        verifier.run_health_checks(topo_bad, phase="after")
        self.assertEqual(verifier.results[-1].status, "FAIL")

        verifier.add(
            vns.CheckResult(
                id="err_probe",
                group="Acceso directo",
                name="Sonda con error",
                mandatory=True,
                origin="test",
                destination="test",
                expected="BLOCKED",
                observed="ERROR",
                status="ERROR",
                duration_ms=1.0,
            )
        )
        rep = verifier.build_report()
        self.assertFalse(rep["summary"]["executed_passed"])
        self.assertEqual(rep["summary"]["errored"], 1)
        self.assertEqual(rep["summary"]["overall"], "FAIL")
        self.assertEqual(vns.exit_code_for_report(rep), 1)


if __name__ == "__main__":
    unittest.main()
