import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from configuration import ConfigurationError
from container_entrypoint import postgres_command, validate_startup
from prepare_tls import TlsError, prepare_tls
from test_configuration import configured_environment


class ContainerConfigurationTests(unittest.TestCase):
    def environment(self):
        return dict(configured_environment(), POSTGRES_PASSWORD="admin-test-only")

    def test_refuses_admin_defaults_trust_and_wrong_development_gate(self):
        for changes in (
            {"POSTGRES_PASSWORD": ""},
            {"POSTGRES_USER": "other"},
            {"POSTGRES_HOST_AUTH_METHOD": "trust"},
            {"PROMETEO_ENV": "production", "PROMETEO_ENABLE_DEVELOPMENT_FIXTURES": "1"},
            {"PROMETEO_ENABLE_DEVELOPMENT_FIXTURES": "yes"},
            {"POSTGRES_PASSWORD": "secret-identity"},
        ):
            with self.subTest(changes=changes):
                with self.assertRaises(ConfigurationError):
                    validate_startup(dict(self.environment(), **changes))
        validate_startup(self.environment())

    def test_refuses_unmarked_existing_cluster_but_accepts_completed_new_cluster(self):
        with tempfile.TemporaryDirectory(dir="/tmp/opencode") as directory:
            environment = dict(self.environment(), PGDATA=directory)
            Path(directory, "PG_VERSION").write_text("17\n")
            with self.assertRaises(ConfigurationError):
                validate_startup(environment)
            Path(directory, ".prometeo_initialized").write_text("1\n")
            validate_startup(environment)

    def test_tls_and_hba_cannot_be_overridden_by_earlier_postgres_arguments(self):
        command = postgres_command(["postgres", "-c", "ssl=off", "-c", "hba_file=/wrong"])
        self.assertEqual(command[0], "/usr/local/bin/docker-entrypoint.sh")
        self.assertEqual(command[1], "postgres")
        self.assertGreater(command.index("ssl=on"), command.index("ssl=off"))
        self.assertGreater(
            command.index("hba_file=/etc/prometeo/pg_hba.conf"), command.index("hba_file=/wrong")
        )
        self.assertIn("ssl_key_file=/run/postgres_tls/postgres.key", command)


@unittest.skipUnless(shutil.which("openssl"), "openssl no disponible")
class TlsTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temporary = tempfile.TemporaryDirectory(dir="/tmp/opencode")
        cls.source = Path(cls.temporary.name) / "source"
        cls.source.mkdir()

        def openssl(*arguments):
            subprocess.run(
                ["openssl", *arguments], cwd=cls.source, check=True,
                capture_output=True, text=True,
            )

        openssl("req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
                "-subj", "/CN=Ephemeral unit test CA", "-keyout", "ca.key", "-out", "ca.crt")
        openssl("req", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=postgres",
                "-addext", "subjectAltName=DNS:postgres",
                "-keyout", "postgres.key", "-out", "postgres.csr")
        openssl("x509", "-req", "-in", "postgres.csr", "-CA", "ca.crt", "-CAkey", "ca.key",
                "-CAcreateserial", "-days", "1", "-copy_extensions", "copy",
                "-out", "postgres.crt")

    @classmethod
    def tearDownClass(cls):
        cls.temporary.cleanup()

    def test_validates_and_copies_tls_with_private_runtime_permissions_without_changing_source(self):
        before = {
            path.name: (path.read_bytes(), path.stat().st_mode)
            for path in self.source.iterdir()
        }
        destination = Path(self.temporary.name) / "runtime"
        prepare_tls(self.source, destination, os.getuid(), os.getgid())
        self.assertEqual(destination.stat().st_mode & 0o777, 0o700)
        for filename in ("postgres.crt", "postgres.key", "ca.crt"):
            target = destination / filename
            self.assertEqual(target.read_bytes(), (self.source / filename).read_bytes())
            self.assertEqual(target.stat().st_uid, os.getuid())
            self.assertEqual(target.stat().st_mode & 0o777, 0o600)
        self.assertEqual(before, {
            path.name: (path.read_bytes(), path.stat().st_mode)
            for path in self.source.iterdir()
        })

    def test_missing_or_invalid_material_fails_without_runtime_files(self):
        with tempfile.TemporaryDirectory(dir="/tmp/opencode") as directory:
            source = Path(directory) / "invalid"
            source.mkdir()
            destination = Path(directory) / "runtime"
            with self.assertRaises(TlsError):
                prepare_tls(source, destination, os.getuid(), os.getgid())
            for filename in ("postgres.crt", "postgres.key", "ca.crt"):
                (source / filename).write_text("not a certificate or private key")
            with self.assertRaises(TlsError):
                prepare_tls(source, destination, os.getuid(), os.getgid())
            self.assertFalse(destination.exists())
