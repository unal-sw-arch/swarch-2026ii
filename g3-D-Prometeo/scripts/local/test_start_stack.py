"""Contrato del arranque único, con Docker y Python simulados."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = Path(__file__).with_name("start_stack.sh")
BASH = shutil.which("bash")


class StartStackTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(dir="/tmp/opencode")
        self.local = Path(self.temp.name) / "local"
        (self.local / "ca").mkdir(parents=True)
        (self.local / "ca" / "ca.crt").write_text("FAKE CERTIFICATE\n")
        (self.local / "rabbitmq").mkdir()
        (self.local / "rabbitmq" / "p2b.env").write_text("")
        (self.local / "rabbitmq" / "operation.env").write_text("")
        (self.local / "dev.env").write_text(
            "COMPOSE_PROJECT_NAME=prometeologin\n"
            "PUBLIC_API_ORIGIN=https://prometeo:8443\n"
            "REALTIME_PUBLIC_ORIGIN=wss://prometeo:9443\n"
            "POSTGRES_PASSWORD=no-se-debe-imprimir\n"
        )
        self.bin = Path(self.temp.name) / "bin"
        self.bin.mkdir()
        self.calls = Path(self.temp.name) / "calls.log"
        self.calls.write_text("")
        for name in ("docker", "python3"):
            stub = self.bin / name
            stub.write_text(
                '#!/bin/sh\n'
                f'printf "{name} %s\\n" "$*" >> "$CALLS"\n'
            )
            stub.chmod(0o755)
        self.environment = {
            **os.environ,
            "PROMETEO_LOCAL_DIR": str(self.local),
            "CALLS": str(self.calls),
            "PATH": f"{self.bin}:{os.environ['PATH']}",
        }

    def tearDown(self):
        self.temp.cleanup()

    def run_script(self, *arguments):
        return subprocess.run(
            [BASH, str(SCRIPT), *arguments],
            capture_output=True, text=True, env=self.environment, cwd=ROOT,
        )

    def logged(self):
        return self.calls.read_text().splitlines()

    def assert_in_order(self, expected):
        lines = self.logged()
        position = 0
        for fragment in expected:
            while position < len(lines) and fragment not in lines[position]:
                position += 1
            self.assertLess(position, len(lines), f"no se ejecutó: {fragment}")
            position += 1

    def test_help(self):
        result = self.run_script("--help")
        self.assertEqual(result.returncode, 0)
        self.assertIn("start_stack.sh", result.stdout)
        self.assertIn("--no-build", result.stdout)

    def test_missing_environment_requires_a_host(self):
        shutil.rmtree(self.local)
        result = self.run_script()
        self.assertEqual(result.returncode, 1)
        self.assertIn("--host", result.stderr)
        self.assertEqual(self.logged(), ["docker compose version"])

    def test_starts_everything_in_order(self):
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        prefix = (f"docker compose --env-file {self.local}/dev.env "
                  f"--project-name prometeologin")
        self.assert_in_order([
            f"{prefix} up -d --wait --build postgres rabbitmq",
            f"{prefix} exec -T --user postgres "
            "-e PGHOST=/var/run/postgresql -e PGUSER=postgres "
            "postgres python3 -B /opt/prometeo/postgres/initialize.py",
            f"python3 -B {ROOT}/scripts/local/provision_identity_amqp.py "
            f"--local-dir {self.local} --project-name prometeologin "
            f"--credentials-file {self.local}/rabbitmq/p2b.env",
            f"python3 -B {ROOT}/scripts/local/provision_operation_amqp.py "
            f"--local-dir {self.local} --project-name prometeologin "
            f"--credentials-file {self.local}/rabbitmq/operation.env",
            f"{prefix} --profile realtime up -d --wait --build",
        ])
        self.assertIn("https://prometeo:8443", result.stdout)
        self.assertIn("wss://prometeo:9443", result.stdout)
        self.assertNotIn("no-se-debe-imprimir", result.stdout + result.stderr)

    def test_no_build_only_starts(self):
        result = self.run_script("--no-build")
        self.assertEqual(result.returncode, 0, result.stderr)
        up = [line for line in self.logged() if " up -d --wait" in line]
        self.assertEqual(len(up), 2)
        self.assertTrue(all("--build" not in line for line in up))

    def test_hosts_apply_prepare_in_place(self):
        result = self.run_script(
            "--host", "prometeo", "--host", "192.168.0.41",
            "--enable-development-fixtures", "--realtime-port", "9444",
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(
            self.logged()[1],
            f"python3 -B {ROOT}/scripts/local/prepare_dev.py "
            "--host prometeo --host 192.168.0.41 "
            "--enable-development-fixtures --realtime-port 9444",
        )

    def test_dry_run_prints_without_starting(self):
        result = self.run_script("--dry-run")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("+ docker compose", result.stdout)
        self.assertIn("python3 -B", result.stdout)
        self.assertFalse(any(" up " in line for line in self.logged()))

    def test_realtime_port_requires_prepare(self):
        result = self.run_script("--realtime-port", "9444")
        self.assertEqual(result.returncode, 1)
        self.assertIn("--prepare", result.stderr)

    def test_rejects_unknown_option(self):
        result = self.run_script("--wat")
        self.assertEqual(result.returncode, 1)
        self.assertIn("opción desconocida", result.stderr)


if __name__ == "__main__":
    unittest.main()
