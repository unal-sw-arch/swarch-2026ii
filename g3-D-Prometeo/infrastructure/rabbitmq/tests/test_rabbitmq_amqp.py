"""Fase (b): AMQP y ACL; además, unitarias puras del arnés.

Detalle importante verificado contra el broker real: `basic_publish` es
asíncrono. La denegación de escritura por ACL no aparece en la llamada, sino al
forzar E/S (`process_data_events`), cuando el broker cierra el canal con 403.
Las pruebas afirman ese orden para que el resultado no se confunda con un
fallo del cliente.

Las pruebas de integración se omiten salvo `PROMETEO_RABBITMQ_IT=1` y pika
disponible; no se ejecutan en la suite unitaria del host.
"""
from pathlib import Path
import json
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import rabbitmq_test_support as support  # noqa: E402


INTEGRATION = support.pika_available() and support.it_enabled()
INTEGRATION_REASON = "requiere contenedor, broker y PROMETEO_RABBITMQ_IT=1"
CLIENT_PASSWORD = "a" * 32
WORKER_PASSWORD = "b" * 32
CREDENTIALS_TEXT = (
    f"PROMETEO_RABBITMQ_CLIENT_USER={support.CLIENT_USER}\n"
    f"PROMETEO_RABBITMQ_CLIENT_PASSWORD={CLIENT_PASSWORD}\n"
    f"PROMETEO_RABBITMQ_WORKER_USER={support.WORKER_USER}\n"
    f"PROMETEO_RABBITMQ_WORKER_PASSWORD={WORKER_PASSWORD}\n"
)


def credentials_file(directory, text=CREDENTIALS_TEXT, mode=0o600):
    path = Path(directory) / "credentials.env"
    path.write_text(text)
    path.chmod(mode)
    return path


class CredentialsParsingTests(unittest.TestCase):
    def setUp(self):
        self.temporary = support.temporary_directory()

    def tearDown(self):
        self.temporary.cleanup()

    def test_reads_exact_accounts_and_hides_passwords_in_repr(self):
        accounts = support.load_credentials(credentials_file(self.temporary.name))
        self.assertEqual(set(accounts), {"client", "worker"})
        self.assertEqual(accounts["client"].user, support.CLIENT_USER)
        self.assertEqual(accounts["worker"].user, support.WORKER_USER)
        for account in accounts.values():
            self.assertNotIn(account.password, repr(account))
        self.assertEqual(sorted(support.credential_secrets(
            credentials_file(self.temporary.name))), sorted([CLIENT_PASSWORD, WORKER_PASSWORD]))

    def test_insecure_or_invalid_files_fail_closed_without_values(self):
        cases = {
            "permisos": (CREDENTIALS_TEXT, 0o644),
            "usuario": (CREDENTIALS_TEXT.replace(support.CLIENT_USER, "otro"), 0o600),
            "secreto": (CREDENTIALS_TEXT.replace(CLIENT_PASSWORD, "no-hex"), 0o600),
            "repetido": (CREDENTIALS_TEXT.replace(WORKER_PASSWORD, CLIENT_PASSWORD), 0o600),
            "clave-extra": (CREDENTIALS_TEXT + "EXTRA=1\n", 0o600),
        }
        for name, (text, mode) in cases.items():
            with self.subTest(name):
                path = credentials_file(self.temporary.name, text, mode)
                with self.assertRaises(support.SettingsError) as caught:
                    support.load_credentials(path)
                self.assertNotIn(CLIENT_PASSWORD, str(caught.exception))
                self.assertNotIn(WORKER_PASSWORD, str(caught.exception))

    def test_missing_file_is_a_settings_error(self):
        with self.assertRaises(support.SettingsError):
            support.load_credentials(Path(self.temporary.name) / "nada")


def fixture_raw():
    """Salida mínima equivalente a `rabbitmqctl ... --formatter json`."""
    return {
        "vhosts": json.dumps([{"name": support.VHOST}]),
        "users": json.dumps([
            {"user": support.CLIENT_USER, "tags": []},
            {"user": support.WORKER_USER, "tags": []},
        ]),
        "permissions": json.dumps([
            {"user": support.CLIENT_USER,
             "configure": support.EXPECTED_PERMISSIONS[support.CLIENT_USER][0],
             "write": support.EXPECTED_PERMISSIONS[support.CLIENT_USER][1],
             "read": support.EXPECTED_PERMISSIONS[support.CLIENT_USER][2]},
            {"user": support.WORKER_USER,
             "configure": support.EXPECTED_PERMISSIONS[support.WORKER_USER][0],
             "write": support.EXPECTED_PERMISSIONS[support.WORKER_USER][1],
             "read": support.EXPECTED_PERMISSIONS[support.WORKER_USER][2]},
        ]),
        "exchanges": json.dumps([
            {"name": "", "type": "direct", "durable": True, "auto_delete": False,
             "internal": False},
            {"name": "amq.topic", "type": "topic", "durable": True,
             "auto_delete": False, "internal": False},
            *[{"name": name, "type": kind, "durable": durable,
               "auto_delete": False, "internal": False}
              for name, (kind, durable) in support.EXPECTED_EXCHANGES.items()],
        ]),
        "queues": json.dumps([
            {"name": name, "type": kind, "durable": durable, "auto_delete": False,
             "arguments": [["x-queue-type", "longstr", kind]]}
            for name, (kind, durable) in support.EXPECTED_QUEUES.items()
        ]),
        "bindings": json.dumps([
            {"source_name": source, "destination_name": destination,
             "destination_kind": kind, "routing_key": routing_key, "arguments": []}
            for source, destination, kind, routing_key in support.EXPECTED_BINDINGS
        ]),
    }


class TopologySnapshotTests(unittest.TestCase):
    def test_normalizes_sorts_and_has_no_gaps(self):
        snapshot = support.build_snapshot(fixture_raw())
        self.assertEqual(snapshot["vhosts"], [support.VHOST])
        self.assertEqual([queue["name"] for queue in snapshot["queues"]],
                         sorted(support.EXPECTED_QUEUES))
        self.assertEqual(support.topology_gaps(snapshot), [])
        self.assertEqual(support.topology_differences(snapshot, snapshot), {})

    def test_detects_missing_queue_and_changed_acl(self):
        missing = support.build_snapshot(fixture_raw())
        missing["queues"] = [queue for queue in missing["queues"]
                             if queue["name"] != support.SMOKE_QUEUE]
        self.assertTrue(any(support.SMOKE_QUEUE in gap
                            for gap in support.topology_gaps(missing)))

        changed = support.build_snapshot(fixture_raw())
        changed["permissions"][0]["write"] = ".*"
        self.assertTrue(any(support.CLIENT_USER in gap
                            for gap in support.topology_gaps(changed)))
        differences = support.topology_differences(support.build_snapshot(fixture_raw()),
                                                   changed)
        self.assertEqual(set(differences), {"permissions"})

    def test_detects_extra_users_and_missing_bindings(self):
        extra = support.build_snapshot(fixture_raw())
        extra["users"].append({"user": "guest", "tags": ["administrator"]})
        gaps = support.topology_gaps(extra)
        self.assertIn("usuario no aprobado: guest", gaps)

        broken = support.build_snapshot(fixture_raw())
        broken["bindings"] = [row for row in broken["bindings"]
                              if row["routing_key"] != support.REPLY_ROUTING_KEY]
        self.assertTrue(any("binding ausente" in gap
                            for gap in support.topology_gaps(broken)))


class MarkerTests(unittest.TestCase):
    def test_marker_is_stable_and_parseable(self):
        body = support.marker_body("abcd123456")
        self.assertEqual(body, support.marker_body("abcd123456"))
        self.assertEqual(support.parse_marker(body)["run_id"], "abcd123456")
        self.assertEqual(support.parse_marker(body.encode())["kind"],
                         "p1-persistent-marker")

    def test_foreign_or_broken_markers_are_rejected(self):
        for body in (b"no-json", b"[]", b'{"kind":"otro","run_id":"x"}',
                     b'{"kind":"p1-persistent-marker"}'):
            with self.subTest(body):
                self.assertIsNone(support.parse_marker(body))


class DenialOracleTests(unittest.TestCase):
    """Oráculo puro: no acepta ausencia de cierre ni errores locales/cliente."""

    def test_only_broker_403_with_access_refused_is_accepted(self):
        accepted = support.classify_close(
            "broker", 403, "ACCESS_REFUSED - access to exchange refused for user")
        self.assertTrue(accepted.access_refused)
        rejected = [
            ("client", 403, "ACCESS_REFUSED"),
            ("local", None, ""),
            ("broker-connection", 320, "CONNECTION_FORCED"),
            ("broker", 404, "NOT_FOUND"),
            ("broker", 403, "PRECONDITION_FAILED"),
            ("broker", 403, ""),
            ("broker", None, "ACCESS_REFUSED"),
        ]
        for origin, code, text in rejected:
            with self.subTest(origin=origin, code=code, text=text):
                self.assertFalse(
                    support.classify_close(origin, code, text).access_refused)

    def test_oracle_rejects_an_absent_or_local_error(self):
        with self.assertRaises(AssertionError) as absent:
            support.assert_access_refused(None)
        self.assertIn("no es una denegación ACL", str(absent.exception))
        with self.assertRaises(AssertionError):
            support.assert_access_refused(RuntimeError("fallo local"))

    def test_verdict_describes_the_channel_close(self):
        description = support.classify_close("local", None, "").describe()
        self.assertIn("origin=local", description)
        self.assertIn("reply_code", description)
        self.assertIn("reply_text", description)


@unittest.skipUnless(support.pika_available(), "requiere pika instalado")
class DenialErrorTypesTests(unittest.TestCase):
    def test_only_broker_channel_close_is_accepted(self):
        self.assertEqual(
            support.denial_errors(),
            (support.pika.exceptions.ChannelClosedByBroker,))
        self.assertNotIn(support.pika.exceptions.ChannelWrongStateError,
                         support.denial_errors())


@unittest.skipUnless(INTEGRATION, INTEGRATION_REASON)
class AclIntegrationTests(unittest.TestCase):
    """Publicación, RPC y negativos cruzados contra el broker real."""

    @classmethod
    def setUpClass(cls):
        cls.settings = support.integration_settings()

    def connect(self, kind):
        connection = support.connect(self.settings, kind)
        self.addCleanup(connection.close)
        return connection

    def body(self, label):
        return f"p1-{label}-{self.settings.run_id}".encode()

    def assert_broker_denial(self, error):
        support.assert_access_refused(error)

    def assert_publish_denied(self, kind, exchange, routing_key):
        connection = self.connect(kind)
        probe = support.probe_publish_denial(connection, exchange, routing_key)
        self.assertTrue(
            probe.returned_while_open,
            "basic_publish debe retornar antes de que la ACL cierre el canal")
        self.assert_broker_denial(probe.error)

    def assert_read_denied(self, kind, queue):
        channel = self.connect(kind).channel()
        with self.assertRaises(support.denial_errors()) as caught:
            channel.basic_get(queue, auto_ack=True)
        self.assert_broker_denial(caught.exception)

    def assert_configure_denied(self, kind):
        channel = self.connect(kind).channel()
        with self.assertRaises(support.denial_errors()) as caught:
            channel.queue_declare(queue=f"p1-intruso-{self.settings.run_id}")
        self.assert_broker_denial(caught.exception)

    def test_topic_publication_is_consumed_from_smoke_queue(self):
        body = self.body("topic")
        self.connect("client").channel().basic_publish(
            support.TOPIC_EXCHANGE, support.SMOKE_ROUTING_KEY, body)
        method, _, received = support.wait_for_message(
            self.connect("worker"), support.SMOKE_QUEUE)
        self.assertIsNotNone(method, "sin mensaje en la cola smoke")
        self.assertEqual(received, body)

    def test_rpc_request_reply_keeps_correlation_id(self):
        correlation = self.body("corr").decode()
        self.connect("client").channel().basic_publish(
            support.REQUEST_EXCHANGE, support.REQUEST_ROUTING_KEY, b"ping",
            properties=support.pika.BasicProperties(
                reply_to=support.REPLY_EXCHANGE, correlation_id=correlation))
        method, request, _ = support.wait_for_message(
            self.connect("worker"), support.REQUEST_QUEUE)
        self.assertIsNotNone(method, "sin petición en la cola RPC")
        self.assertEqual(request.correlation_id, correlation)
        worker = self.connect("worker")
        worker.channel().basic_publish(
            support.REPLY_EXCHANGE, support.REPLY_ROUTING_KEY, b"pong",
            properties=support.pika.BasicProperties(
                correlation_id=request.correlation_id))
        method, reply, received = support.wait_for_message(
            self.connect("client"), support.REPLY_QUEUE)
        self.assertIsNotNone(method, "sin respuesta RPC")
        self.assertEqual(reply.correlation_id, correlation)
        self.assertEqual(received, b"pong")

    def test_client_cannot_write_the_reply_exchange(self):
        self.assert_publish_denied("client", support.REPLY_EXCHANGE,
                                   support.REPLY_ROUTING_KEY)

    def test_client_cannot_read_the_worker_queue(self):
        self.assert_read_denied("client", support.SMOKE_QUEUE)

    def test_client_cannot_configure_queues(self):
        self.assert_configure_denied("client")

    def test_worker_cannot_write_the_topic_exchange(self):
        self.assert_publish_denied("worker", support.TOPIC_EXCHANGE,
                                   support.SMOKE_ROUTING_KEY)

    def test_worker_cannot_read_the_client_reply_queue(self):
        self.assert_read_denied("worker", support.REPLY_QUEUE)

    def test_worker_cannot_configure_queues(self):
        self.assert_configure_denied("worker")

    def test_publish_without_forced_io_is_not_a_denial(self):
        connection = self.connect("client")
        probe = support.probe_publish_denial(
            connection, support.REPLY_EXCHANGE, support.REPLY_ROUTING_KEY,
            drain_events=False)
        self.assertTrue(probe.returned_while_open)
        self.assertIsNone(probe.error,
                          "sin forzar E/S no hay cierre del broker que clasificar")
        with self.assertRaises(AssertionError):
            support.assert_access_refused(probe.error)
        # El cierre 403 sí estaba pendiente; consumirlo evita dejar la conexión
        # con eventos sin procesar y demuestra que hacía falta forzar E/S.
        with self.assertRaises(support.denial_errors()):
            support.drain(connection)

    def test_oracle_rejects_client_side_channel_state_error(self):
        connection = self.connect("client")
        channel = connection.channel()
        channel.close()
        with self.assertRaises(support.pika.exceptions.AMQPError) as caught:
            channel.basic_publish(support.REPLY_EXCHANGE,
                                  support.REPLY_ROUTING_KEY, b"denied")
        with self.assertRaises(AssertionError):
            support.assert_access_refused(caught.exception)

    def test_a_denied_channel_does_not_break_new_connections(self):
        self.assert_publish_denied("client", support.REPLY_EXCHANGE,
                                   support.REPLY_ROUTING_KEY)
        body = self.body("recovery")
        self.connect("client").channel().basic_publish(
            support.TOPIC_EXCHANGE, support.SMOKE_ROUTING_KEY, body)
        method, _, received = support.wait_for_message(
            self.connect("worker"), support.SMOKE_QUEUE)
        self.assertIsNotNone(method)
        self.assertEqual(received, body)


if __name__ == "__main__":
    unittest.main()
