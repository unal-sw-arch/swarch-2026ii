"""Fase (c): publicar el marcador persistente antes de reiniciar el broker.

Solo integración: se omite salvo `PROMETEO_RABBITMQ_IT=1` y pika disponible.
El mensaje se publica con `delivery_mode=2` en el exchange topic existente; no
se consume ni se declara topología (los usuarios de laboratorio no tienen
permiso `configure`). Deja constancia en `/state/before-restart.json`.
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
class BeforeRestartIntegrationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.settings = support.integration_settings()

    def test_publish_persistent_marker_before_restart(self):
        body = support.marker_body(self.settings.run_id)
        connection = support.connect(self.settings, "client")
        try:
            channel = connection.channel()
            channel.basic_publish(
                support.TOPIC_EXCHANGE, support.SMOKE_ROUTING_KEY, body.encode(),
                properties=support.pika.BasicProperties(
                    delivery_mode=2,
                    content_type="application/json",
                    correlation_id=self.settings.run_id),
            )
            # Fuerza E/S: si la ACL denegara la escritura, el canal se cerraría
            # aquí con 403 en lugar de en basic_publish (asíncrono).
            connection.process_data_events(time_limit=1.0)
            channel.close()
        finally:
            connection.close()
        self.assertEqual(support.parse_marker(body)["run_id"], self.settings.run_id)
        record = self.settings.state_dir / "before-restart.json"
        record.parent.mkdir(parents=True, exist_ok=True)
        record.write_text(json.dumps({
            "marker": body,
            "delivery_mode": 2,
            "queue": support.SMOKE_QUEUE,
            "published": True,
        }, sort_keys=True) + "\n")
        record.chmod(0o600)


if __name__ == "__main__":
    unittest.main()
