"""Fase (d): comprobar marcador, usuarios, ACL y topología tras el reinicio.

Solo integración: se omite salvo `PROMETEO_RABBITMQ_IT=1` y pika disponible. El
orquestador reinicia únicamente el contenedor de esta corrida y captura las
instantáneas antes/después. El marcador se publicó con `delivery_mode=2`; la
cola y el exchange son durables. Eso demuestra supervivencia a un reinicio
ordenado del proceso con el mismo volumen, no entrega garantizada, exactly-once
ni durabilidad ante pérdida del volumen o del nodo.
"""
from pathlib import Path
import json
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import rabbitmq_test_support as support  # noqa: E402


INTEGRATION = support.pika_available() and support.it_enabled()
INTEGRATION_REASON = "requiere contenedor, broker y PROMETEO_RABBITMQ_IT=1"


@unittest.skipUnless(INTEGRATION, INTEGRATION_REASON)
class AfterRestartIntegrationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.settings = support.integration_settings()
        cls.before = support.read_snapshot(cls.settings.snapshot_before)
        cls.after = support.read_snapshot(cls.settings.snapshot_after)

    def connect(self, kind):
        connection = support.connect(self.settings, kind)
        self.addCleanup(connection.close)
        return connection

    def test_marker_survived_restart_as_persistent_message(self):
        method, properties, body = support.wait_for_message(
            self.connect("worker"), support.SMOKE_QUEUE, timeout=30)
        self.assertIsNotNone(method, "el marcador no sobrevivió al reinicio")
        self.assertEqual(body, self.settings.marker.encode())
        self.assertEqual(properties.delivery_mode, 2,
                         "el marcador debe publicarse como mensaje persistente")
        self.assertEqual(support.parse_marker(body)["run_id"], self.settings.run_id)
        record = json.loads(
            (self.settings.state_dir / "before-restart.json").read_text())
        self.assertEqual(record["marker"], self.settings.marker)

    def test_users_acl_and_topology_match_the_pre_restart_snapshot(self):
        differences = support.topology_differences(self.before, self.after)
        self.assertEqual(differences, {})
        self.assertEqual(self.before, self.after)
        self.assertEqual(support.topology_gaps(self.after), [])

    def test_acl_is_still_enforced_after_restart(self):
        probe = support.probe_publish_denial(
            self.connect("worker"), support.TOPIC_EXCHANGE, support.SMOKE_ROUTING_KEY)
        self.assertTrue(probe.returned_while_open)
        support.assert_access_refused(probe.error)
        channel = self.connect("client").channel()
        with self.assertRaises(support.denial_errors()) as caught:
            channel.queue_declare(queue=f"p1-post-restart-{self.settings.run_id}")
        support.assert_access_refused(caught.exception)

    def test_positive_path_still_works_after_restart(self):
        body = f"p1-after-restart-{self.settings.run_id}".encode()
        self.connect("client").channel().basic_publish(
            support.REQUEST_EXCHANGE, support.REQUEST_ROUTING_KEY, body)
        method, _, received = support.wait_for_message(
            self.connect("worker"), support.REQUEST_QUEUE, timeout=30)
        self.assertIsNotNone(method, "sin petición tras el reinicio")
        self.assertEqual(received, body)


if __name__ == "__main__":
    unittest.main()
