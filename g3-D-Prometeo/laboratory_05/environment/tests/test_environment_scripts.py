"""Pruebas de los scripts de entorno del Lab 5 (rol P3).

    python3 -B -m unittest discover -s laboratory_05/environment/tests -v

Las pruebas de integración levantan un stack falso HTTPS/WSS en 127.0.0.1
(``fake_stack.py``); necesitan OpenSSL, igual que ``scripts/tests``. La prueba
real de ``db_snapshot.py`` contra PostgreSQL se documenta en el README del
directorio, porque requiere un servidor PostgreSQL.
"""
from __future__ import annotations

import contextlib
import csv
import io
import json
import os
from pathlib import Path
import stat
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
sys.path.insert(0, str(HERE))

import check_jmeter_host  # noqa: E402
import check_readme  # noqa: E402
import db_snapshot  # noqa: E402
import lab05_common  # noqa: E402
import monitor  # noqa: E402
import seed_load_data  # noqa: E402
import smoke_realtime  # noqa: E402
import wss_client  # noqa: E402
from fake_stack import FakeStack  # noqa: E402


def quiet(function, *args, **kwargs):
    with contextlib.redirect_stdout(io.StringIO()) as output:
        result = function(*args, **kwargs)
    return result, output.getvalue()


class SeedLogicTest(unittest.TestCase):
    def test_waiters_are_interleaved_between_halls(self):
        halls = [11, 12, 13, 14]
        assigned = [seed_load_data.hall_for_waiter(index, halls) for index in range(20)]
        self.assertEqual(assigned[:4], halls)
        self.assertEqual([assigned.count(hall) for hall in halls], [5, 5, 5, 5])

    def test_csv_round_trip_keeps_passwords_and_products(self):
        waiters = [{"index": 1, "username": "b", "password": "p,2\"x", "userId": 8, "hallId": 2},
                   {"index": 0, "username": "a", "password": "p1", "userId": 7, "hallId": 1}]
        products = [{"id": number} for number in range(31, 36)]
        text = seed_load_data.render_csv(waiters, products)
        rows = list(csv.DictReader(io.StringIO(text)))
        self.assertEqual([row["username"] for row in rows], ["a", "b"])
        self.assertEqual(rows[1]["product_id_5"], "35")
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "w.csv"
            path.write_text(text)
            self.assertEqual(seed_load_data.read_saved_passwords(path), {"a": "p1", "b": "p,2\"x"})

    def test_existing_waiter_without_saved_password_requires_reset(self):
        api = mock.Mock()
        api.employees.return_value = [{"id": 5, "username": "lab5_mesero01", "role": "waiter",
                                       "active": True}]
        api.create_employee.side_effect = lambda username, *_: {"id": 100, "username": username}
        with self.assertRaisesRegex(lab05_common.Lab05Error, "--reset-passwords"):
            seed_load_data.ensure_waiters(api, {}, False, lambda _: None)
        waiters = seed_load_data.ensure_waiters(api, {}, True, lambda _: None,
                                                password_factory=lambda: "nueva-clave-123")
        api.set_password.assert_called_once_with(5, "nueva-clave-123")
        self.assertEqual(len(waiters), 20)

    def test_projection_timeout_names_missing_halls(self):
        api = mock.Mock()
        api.hall_products.return_value = []
        clock = iter(range(0, 1000, 10))
        with self.assertRaisesRegex(lab05_common.Lab05Error, r"\[1, 2\]"):
            seed_load_data.wait_for_projection(api, [{"id": 1}, {"id": 2}], [{"id": 9}], 30,
                                               lambda _: None, sleep=lambda _: None,
                                               clock=lambda: next(clock))


class MonitorParsingTest(unittest.TestCase):
    def test_sizes_and_docker_stats(self):
        self.assertEqual(monitor.parse_size("1.5KiB"), 1536)
        self.assertEqual(monitor.parse_size("2GB"), 2e9)
        line = json.dumps({"ID": "abc", "Name": "op-1", "CPUPerc": "153.20%",
                           "MemUsage": "512MiB / 7.5GiB", "PIDs": "12"})
        row = monitor.parse_docker_stats(line + "\n")[0]
        self.assertEqual((row["cpu_percent"], row["mem_used_mb"], row["pids"]), (153.2, 512.0, 12))
        self.assertEqual(row["mem_limit_mb"], 7680.0)

    def test_connections_cpu_and_summary(self):
        self.assertEqual(monitor.parse_connections("prometeo_operation|active|3\n"),
                         [("prometeo_operation", "active", 3)])
        self.assertEqual(monitor.cpu_percent((100, 400), (175, 500)), 75.0)
        summary = monitor.summarize([10, 20, 80, 30], 70)
        self.assertEqual((summary["max"], summary["over_threshold"], summary["mean"]), (80, 1, 35.0))

    def test_proc_stat_reader(self):
        with tempfile.NamedTemporaryFile("w", delete=False) as handle:
            handle.write("cpu  10 0 10 70 10 0 0 0 0 0\ncpu0 1 2 3 4\n")
        try:
            self.assertEqual(monitor.read_proc_stat(handle.name), (20, 100))
        finally:
            os.unlink(handle.name)


class SnapshotHelpersTest(unittest.TestCase):
    def test_database_selection(self):
        self.assertEqual(db_snapshot.parse_databases("all"), ["identity", "catalog", "operation"])
        self.assertEqual(db_snapshot.parse_databases("operation, operation"), ["operation"])
        with self.assertRaises(Exception):
            db_snapshot.parse_databases("reports")

    def test_counts_comparison(self):
        self.assertEqual(db_snapshot.parse_row_counts("hall|4\norders|0\n"), {"hall": 4, "orders": 0})
        db_snapshot.compare_counts("db", {"hall": 4}, {"hall": 4})
        with self.assertRaisesRegex(lab05_common.Lab05Error, "hall: esperado 4 y hay 5"):
            db_snapshot.compare_counts("db", {"hall": 4}, {"hall": 5})

    def test_private_directories_are_0700_up_to_lab05(self):
        with tempfile.TemporaryDirectory() as directory:
            leaf = Path(directory) / ".local" / "lab05" / "backups" / "x"
            lab05_common.ensure_private_dir(leaf)
            for path in (leaf, leaf.parent, leaf.parent.parent):
                self.assertEqual(stat.S_IMODE(path.stat().st_mode), 0o700, path)
            target = leaf / "secret.txt"
            lab05_common.write_private_text(target, "x")
            self.assertEqual(stat.S_IMODE(target.stat().st_mode), 0o600)

    def test_stack_requires_prepared_environment(self):
        with tempfile.TemporaryDirectory() as directory:
            with self.assertRaisesRegex(lab05_common.Lab05Error, "dev.env"):
                lab05_common.Stack(Path(directory))

    def test_env_parser_and_compose_labels(self):
        with tempfile.NamedTemporaryFile("w", delete=False) as handle:
            handle.write("# c\nA='x=y'\nB=\"2\"\n\nC=3\n")
        try:
            self.assertEqual(lab05_common.parse_env_file(Path(handle.name)),
                             {"A": "x=y", "B": "2", "C": "3"})
        finally:
            os.unlink(handle.name)
        labels = "com.docker.compose.project=p,com.docker.compose.service=operation"
        self.assertEqual(lab05_common.label_value(labels, "com.docker.compose.service"), "operation")


class WebSocketFramesTest(unittest.TestCase):
    def test_accept_key_matches_rfc_example(self):
        self.assertEqual(wss_client.accept_key("dGhlIHNhbXBsZSBub25jZQ=="),
                         "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=")

    def test_masked_frames_round_trip_with_extended_lengths(self):
        for size in (5, 300, 70000):
            payload = os.urandom(size)
            frame = wss_client.encode_frame(wss_client.OP_TEXT, payload, b"\x01\x02\x03\x04")
            self.assertIsNone(wss_client.decode_frame(frame[:-1]))
            fin, opcode, decoded, used = wss_client.decode_frame(frame + b"extra")
            self.assertEqual((fin, opcode, decoded, used), (True, 1, payload, len(frame)))


class ReadmeCheckTest(unittest.TestCase):
    def test_reports_placeholders_empty_cells_and_links(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "otro.md").write_text("# 5.4 Verificación funcional\n")
            readme = root / "README.md"
            readme.write_text(
                "# Título\n"
                "Texto [completar] y [enlace](otro.md#54-verificación-funcional).\n"
                "[malo](otro.md#no-existe) [roto](falta.md) [web](https://x.org) `[código]`\n"
                "| a | b |\n| --- | ---: |\n| 1 | |\n| `x` | 2 |\n"
                "```\n[en bloque]\n| | |\n```\n"
                "[ancla local](#título)\n")
            problems = check_readme.check(readme)
        text = "\n".join(problems)
        self.assertIn("[completar]", text)
        self.assertIn("ancla inexistente otro.md#no-existe", text)
        self.assertIn("enlace roto falta.md", text)
        self.assertIn(":6: celda(s) vacía(s) en las columnas [2]", text)
        self.assertEqual(len(problems), 4, text)


@unittest.skipIf(os.getuid() == 0, "lab05-docker.sh rechaza root")
class DockerWrapperTest(unittest.TestCase):
    """Comprueba la orden ``docker run`` que arma lab05-docker.sh (sin Docker)."""

    def dry_run(self, *arguments, stack_dir):
        with tempfile.TemporaryDirectory() as bin_dir:
            fake = Path(bin_dir) / "docker"
            fake.write_text("#!/bin/sh\nexit 0\n")
            fake.chmod(0o755)
            environment = dict(os.environ, PATH=f"{bin_dir}:{os.environ['PATH']}")
            environment.pop("PROMETEO_LAB05_TOOLS_IMAGE", None)
            result = subprocess.run(
                ["bash", str(HERE.parent / "lab05-docker.sh"), "--stack-dir", str(stack_dir),
                 "--dry-run", *arguments], capture_output=True, text=True, env=environment,
                check=True)
        return result.stdout.splitlines()[-1]

    def test_same_path_mount_user_network_and_server_name(self):
        with tempfile.TemporaryDirectory() as directory:
            stack = Path(directory).resolve()
            (stack / ".local").mkdir()
            (stack / ".local" / "dev.env").write_text("PUBLIC_API_ORIGIN=https://salon.lan:8443\n")
            command = self.dry_run("seed", "--skip-login-check", stack_dir=stack)
            self.assertIn(f"--volume {stack}:{stack}", command)
            self.assertIn(f"--workdir {stack}", command)
            self.assertIn(f"--user {os.getuid()}:{os.getgid()}", command)
            self.assertIn("--network host", command)
            self.assertIn("--add-host salon.lan:127.0.0.1", command)
            self.assertIn(f"seed_load_data.py --stack-dir {stack} --skip-login-check", command)
            jmeter = self.dry_run("check-jmeter", "--origin", "https://salon.lan:8443",
                                  "--ca", "ca.crt", stack_dir=stack)
            self.assertNotIn("--add-host", jmeter)
            self.assertIn(f"--workdir {Path.cwd().resolve()}", jmeter)
            jmeter = self.dry_run("--server-ip", "192.0.2.7", "check-jmeter", "--origin",
                                  "https://otro.lan:8443", "--ca", "ca.crt", stack_dir=stack)
            self.assertIn("--add-host otro.lan:192.0.2.7", jmeter)


class FakeStackIntegrationTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temporary = tempfile.TemporaryDirectory()
        cls.stack = FakeStack(Path(cls.temporary.name))
        cls.stack_dir = cls.stack.start()
        cls.environment = mock.patch.dict(os.environ, {"PROMETEO_LAB05_ADMIN_PASSWORD": "admin"})
        cls.environment.start()

    @classmethod
    def tearDownClass(cls):
        cls.environment.stop()
        cls.stack.stop()
        cls.temporary.cleanup()

    def common_arguments(self):
        return ["--stack-dir", str(self.stack_dir), "--connect", "127.0.0.1"]

    def test_1_seed_creates_data_and_private_csv(self):
        result, output = quiet(seed_load_data.main, self.common_arguments())
        self.assertEqual(result, 0)
        counters = self.stack.state.counters
        self.assertEqual(counters, {"created_users": 20, "created_halls": 4, "created_products": 5})
        self.assertIn("login comprobado para los 20 meseros", output)
        csv_path = self.stack_dir / ".local" / "lab05" / "waiters.csv"
        self.assertEqual(stat.S_IMODE(csv_path.stat().st_mode), 0o600)
        rows = list(csv.DictReader(io.StringIO(csv_path.read_text())))
        self.assertEqual(len(rows), 20)
        self.assertEqual(len({row["hall_id"] for row in rows[:4]}), 4)
        dataset = json.loads((self.stack_dir / ".local" / "lab05" / "dataset.json").read_text())
        self.assertNotIn("password", json.dumps(dataset))

    def test_2_seed_is_idempotent(self):
        csv_path = self.stack_dir / ".local" / "lab05" / "waiters.csv"
        before = csv_path.read_text()
        result, output = quiet(seed_load_data.main, self.common_arguments() + ["--skip-login-check"])
        self.assertEqual(result, 0)
        self.assertEqual(self.stack.state.counters["created_users"], 20)
        self.assertNotIn("creado", output)
        self.assertEqual(csv_path.read_text(), before)

    def test_3_realtime_smoke_receives_every_order_event(self):
        result, output = quiet(smoke_realtime.main, self.common_arguments()
                               + ["--cycles", "8", "--workers", "3"])
        self.assertEqual(result, 0)
        self.assertIn("pedidos con order.created y order.closed: 8/8", output)

    def test_4_realtime_smoke_fails_when_events_are_lost(self):
        original = self.stack.state.publish

        def lossy(hall_id, kind, entity_id):
            if kind != "order.closed":
                original(hall_id, kind, entity_id)

        with mock.patch.object(self.stack.state, "publish", lossy):
            with self.assertRaisesRegex(lab05_common.Lab05Error, "faltan eventos"):
                quiet(smoke_realtime.main, self.common_arguments()
                      + ["--cycles", "2", "--event-timeout", "1"])

    def test_5_jmeter_host_check(self):
        origin = f"https://localhost:{self.stack.api_port}"
        result, output = quiet(check_jmeter_host.main, [
            "--origin", origin, "--ca", str(self.stack.ca), "--expected-ip", "127.0.0.1",
            "--realtime-origin", f"wss://localhost:{self.stack.rt_port}"])
        self.assertEqual(result, 0, output)
        self.assertIn("desfase de reloj", output)
        result, output = quiet(check_jmeter_host.main, [
            "--origin", self.stack.api_origin, "--ca", str(self.stack.ca),
            "--expected-ip", "192.0.2.10"])
        if result == 1 and "no resuelve" in output:
            self.assertIn("192.0.2.10  prometeo", output)


if __name__ == "__main__":
    unittest.main()
