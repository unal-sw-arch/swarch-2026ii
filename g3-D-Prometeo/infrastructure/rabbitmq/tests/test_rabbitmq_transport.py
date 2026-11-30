"""Fase (a): transporte TLS y rechazos de conexión del broker P1.

Incluye pruebas unitarias puras del arnés (nombres, rutas, dotenv, saneado y
redacción) que no requieren pika, Docker ni broker. Las pruebas de integración
se omiten salvo `PROMETEO_RABBITMQ_IT=1` y pika disponible: corren dentro del
contenedor del arnés, en la red aislada del proyecto.
"""
import json
from pathlib import Path
import socket
import ssl
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import rabbitmq_test_support as support  # noqa: E402


INTEGRATION = support.pika_available() and support.it_enabled()
INTEGRATION_REASON = "requiere contenedor, broker y PROMETEO_RABBITMQ_IT=1"


class ProjectNamingTests(unittest.TestCase):
    def test_run_ids_are_short_lowercase_and_unique(self):
        first, second = support.new_run_id(), support.new_run_id()
        self.assertRegex(first, r"^[0-9a-f]{10}$")
        self.assertNotEqual(first, second)
        self.assertEqual(support.project_name(first), "prometeo-p1-" + first)

    def test_unsafe_run_ids_are_rejected(self):
        for value in ("", "Bad", "a b", "../x", "abc_def", "x" * 40, "A" * 10):
            with self.subTest(value):
                with self.assertRaises(support.SettingsError):
                    support.project_name(value)

    def test_resource_directory_is_private_prefix_under_tmp_opencode(self):
        directory = support.resource_directory("abcd123456")
        self.assertEqual(directory, Path("/tmp/opencode/p1-rabbitmq-abcd123456"))
        self.assertEqual(support.validate_resource_directory(
            directory, "abcd123456"), directory)

    def test_resource_directory_refuses_foreign_paths(self):
        for path in (Path("/home/sisos/Projects/swarch-2026ii/g3-D-Prometeo/.local"),
                     Path("/tmp/opencode/catalog-flutter-e2e-6ms5fffj"),
                     Path("/tmp/opencode/p1-rabbitmq-otro")):
            with self.subTest(path):
                with self.assertRaises(support.SettingsError):
                    support.validate_resource_directory(path, "abcd123456")


class EnvironmentParsingTests(unittest.TestCase):
    def setUp(self):
        self.temporary = support.temporary_directory()

    def tearDown(self):
        self.temporary.cleanup()

    def write(self, text):
        path = Path(self.temporary.name) / "dev.env"
        path.write_text(text)
        return path

    def test_parses_comments_blanks_quotes_and_equals_in_value(self):
        path = self.write(
            "# comentario\n"
            "COMPOSE_PROJECT_NAME=prometeologin\n"
            "PROMETEO_LOCAL_DIR=/tmp/opencode/p1-rabbitmq-abcd123456\n"
            "QUOTED='valor con espacio'\n"
            "CONNINFO=a=b=c\n")
        values = support.read_env_file(path)
        self.assertEqual(values["COMPOSE_PROJECT_NAME"], "prometeologin")
        self.assertEqual(values["QUOTED"], "valor con espacio")
        self.assertEqual(values["CONNINFO"], "a=b=c")
        self.assertNotIn("# comentario", values)

    def test_malformed_lines_fail_closed(self):
        for text in ("SIN_IGUAL\n", "1CLAVE=valor\n", "=valor\n"):
            with self.subTest(text):
                with self.assertRaises(support.SettingsError):
                    support.read_env_file(self.write(text))


class ManifestSanitizationTests(unittest.TestCase):
    def test_sensitive_keys_and_known_secrets_are_redacted(self):
        secrets = ("a" * 32, "b" * 32)
        payload = {
            "project": "prometeo-p1-abcd123456",
            "environment": {"PROMETEO_RABBITMQ_CLIENT_PASSWORD": secrets[0]},
            "log": f"fallo con {secrets[1]} dentro",
            "nested": [{"TOKEN": secrets[0]}, {"ok": "valor"}],
        }
        clean = support.sanitize_manifest(payload, secrets)
        dumped = json.dumps(clean)
        for secret in secrets:
            self.assertNotIn(secret, dumped)
        self.assertEqual(clean["project"], "prometeo-p1-abcd123456")
        self.assertEqual(clean["environment"]["PROMETEO_RABBITMQ_CLIENT_PASSWORD"],
                         support.REDACTED)
        self.assertEqual(clean["nested"][0]["TOKEN"], support.REDACTED)
        self.assertEqual(clean["nested"][1]["ok"], "valor")

    def test_generic_hex_tokens_are_redacted_even_without_a_known_secret(self):
        token = "c" * 32
        clean = support.sanitize_manifest({"nota": f"valor {token}"})
        self.assertNotIn(token, json.dumps(clean))
        self.assertIn(support.REDACTED, clean["nota"])

    def test_redact_text_does_not_touch_longer_hashes(self):
        image_id = "sha256:" + "d" * 64
        self.assertIn(image_id, support.redact_text(image_id, ()))
        self.assertNotIn("e" * 32, support.redact_text("x " + "e" * 32, ()))


@unittest.skipUnless(INTEGRATION, INTEGRATION_REASON)
class TransportIntegrationTests(unittest.TestCase):
    """TLS real contra el broker aislado; sin puertos publicados al host."""

    @classmethod
    def setUpClass(cls):
        cls.settings = support.integration_settings()

    def connect(self, kind="client", **options):
        connection = support.connect(self.settings, kind, **options)
        self.addCleanup(connection.close)
        return connection

    def assert_connection_rejected(self, **options):
        connection = None
        try:
            connection = support.connect(self.settings, **options)
        except support.connection_failure_types():
            return
        connection.close()
        self.fail("la conexión debía rechazarse")

    def assert_port_closed(self, port):
        try:
            connection = socket.create_connection((self.settings.host, port), timeout=3)
        except OSError:
            return
        connection.close()
        self.fail(f"el puerto {port} aceptó una conexión")

    def test_tls_accepts_the_prepared_ca_and_rabbitmq_hostname(self):
        self.assertTrue(self.connect().is_open)

    def test_negotiated_tls_version_is_12_or_13(self):
        version = support.raw_tls_handshake(
            self.settings, ssl.TLSVersion.TLSv1_2, ssl.TLSVersion.TLSv1_3)
        self.assertIn(version, ("TLSv1.2", "TLSv1.3"))

    def assert_legacy_tls_rejected(self, version):
        """TLS 1.0/1.1 no completan handshake.

        Si el OpenSSL del cliente se niega a ofrecer la versión, tampoco existe
        canal; el límite de interpretación está documentado en el README.
        """
        try:
            negotiated = support.raw_tls_handshake(self.settings, version, version)
        except (ssl.SSLError, ValueError, OSError):
            return
        self.fail(f"se negoció {negotiated} en lugar de rechazar la versión")

    def test_tls_10_is_rejected(self):
        self.assert_legacy_tls_rejected(ssl.TLSVersion.TLSv1)

    def test_tls_11_is_rejected(self):
        self.assert_legacy_tls_rejected(ssl.TLSVersion.TLSv1_1)

    def test_foreign_ca_is_rejected(self):
        foreign = Path("/etc/ssl/certs/ca-certificates.crt")
        if not foreign.is_file():
            self.skipTest("sin almacén de CAs del sistema en la imagen")
        self.assert_connection_rejected(kind="client", cafile=foreign)

    def test_wrong_server_hostname_is_rejected(self):
        self.assert_connection_rejected(kind="client", server_hostname="identity")

    def test_plain_amqp_port_5672_is_closed(self):
        self.assert_port_closed(5672)

    def test_management_port_15672_is_closed(self):
        self.assert_port_closed(15672)

    def test_invalid_password_is_rejected(self):
        self.assert_connection_rejected(kind="client", password="not-the-password")

    def test_unknown_vhost_is_rejected(self):
        self.assert_connection_rejected(kind="client", virtual_host="/vhost-inexistente")

    def test_guest_user_is_not_available(self):
        self.assert_connection_rejected(user="guest", password="guest")


if __name__ == "__main__":
    unittest.main()
