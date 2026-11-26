"""Interfaz del lanzador de Flutter, sin abrir ventanas ni contactar servidores."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = Path(__file__).with_name("run_flutter.sh")
BASH = shutil.which("bash")
CA_MARKER = "--dart-define=PROMETEO_CA_CERT_BASE64="


class RunFlutterTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(dir="/tmp/opencode")
        self.local = Path(self.temp.name) / "local"
        (self.local / "ca").mkdir(parents=True)
        (self.local / "ca" / "ca.crt").write_text("FAKE CERTIFICATE\n")
        (self.local / "dev.env").write_text(
            "PUBLIC_API_ORIGIN=https://192.0.2.10:8443\n"
            "REALTIME_PUBLIC_ORIGIN=wss://192.0.2.10:9443\n"
            "POSTGRES_PASSWORD=no-se-debe-imprimir\n"
        )
        self.bin = Path(self.temp.name) / "bin"
        self.bin.mkdir()
        self.stub = self.bin / "flutter"
        self.stub.write_text('#!/bin/sh\nprintf "stub %s\\n" "$*"\n')
        self.stub.chmod(0o755)
        self.without_flutter = Path(self.temp.name) / "no-flutter"
        self.without_flutter.mkdir()
        for tool in ("python3", "sed", "head", "tr", "dirname"):
            (self.without_flutter / tool).symlink_to(shutil.which(tool))
        self.environment = {
            **os.environ,
            "PROMETEO_LOCAL_DIR": str(self.local),
            "PATH": f"{self.bin}:{os.environ['PATH']}",
        }

    def tearDown(self):
        self.temp.cleanup()

    def run_script(self, *arguments, environment=None):
        return subprocess.run(
            [BASH, str(SCRIPT), *arguments],
            capture_output=True, text=True, env=environment or self.environment,
            cwd=ROOT,
        )

    def test_rejects_missing_material_with_preparation_command(self):
        shutil.rmtree(self.local)
        result = self.run_script("admin", "--dry-run")
        self.assertEqual(result.returncode, 1)
        self.assertIn("prepare_dev.py", result.stderr)

    def test_rejects_missing_certificate(self):
        (self.local / "ca" / "ca.crt").unlink()
        result = self.run_script("admin", "--dry-run")
        self.assertEqual(result.returncode, 1)
        self.assertIn("ca.crt", result.stderr)

    def test_rejects_unknown_client(self):
        result = self.run_script("cajero", "--dry-run")
        self.assertEqual(result.returncode, 1)
        self.assertIn("cliente desconocido", result.stderr)

    def test_requires_a_client(self):
        self.assertEqual(self.run_script().returncode, 2)

    def test_rejects_non_https_origin(self):
        (self.local / "dev.env").write_text("PUBLIC_API_ORIGIN=http://192.0.2.10:8443\n")
        result = self.run_script("admin", "--dry-run")
        self.assertEqual(result.returncode, 1)
        self.assertIn("https", result.stderr)

    def test_rejects_non_wss_realtime_origin(self):
        (self.local / "dev.env").write_text(
            "PUBLIC_API_ORIGIN=https://192.0.2.10:8443\n"
            "REALTIME_PUBLIC_ORIGIN=ws://192.0.2.10:9443\n"
        )
        result = self.run_script("admin", "--dry-run")
        self.assertEqual(result.returncode, 1)
        self.assertIn("wss", result.stderr)

    def test_rejects_missing_flutter(self):
        environment = {**self.environment, "PATH": str(self.without_flutter)}
        result = self.run_script("admin", "--dry-run", environment=environment)
        self.assertEqual(result.returncode, 1)
        self.assertIn("flutter", result.stderr)

    def test_dry_run_shows_native_command_with_masked_ca(self):
        result = self.run_script("admin", "--dry-run")
        self.assertEqual(result.returncode, 0)
        self.assertIn(f"{ROOT}/apps/admin_client", result.stdout)
        self.assertIn("flutter run -d linux", result.stdout)
        self.assertIn("RESTAURANT_API_URL=https://192.0.2.10:8443", result.stdout)
        self.assertIn("REALTIME_PUBLIC_ORIGIN=wss://192.0.2.10:9443", result.stdout)
        self.assertIn(f"{CA_MARKER}<ca-local>", result.stdout)
        self.assertNotIn("POSTGRES_PASSWORD", result.stdout + result.stderr)

    def test_dry_run_avoids_ca_define_on_web(self):
        result = self.run_script("operational", "-d", "chrome", "--dry-run")
        self.assertEqual(result.returncode, 0)
        self.assertIn(f"{ROOT}/apps/operational_client", result.stdout)
        self.assertNotIn(CA_MARKER, result.stdout)
        self.assertIn("REALTIME_PUBLIC_ORIGIN=wss://192.0.2.10:9443", result.stdout)
        self.assertIn("navegador", result.stderr)

    def test_passes_extra_flutter_arguments(self):
        result = self.run_script("admin", "--dry-run", "--", "--release")
        self.assertEqual(result.returncode, 0)
        self.assertIn("--release", result.stdout)


if __name__ == "__main__":
    unittest.main()
