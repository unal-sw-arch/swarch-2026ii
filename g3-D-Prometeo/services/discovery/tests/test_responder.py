"""Pruebas del respondedor de descubrimiento, sin red real."""
import json
import unittest
from unittest import mock

import responder


ENV = {
    "PUBLIC_API_ORIGIN": "https://prometeo:8443",
    "REALTIME_PUBLIC_ORIGIN": "wss://prometeo:9443",
}


def request(nonce="nonce-1234"):
    return json.dumps({
        "protocol": responder.PROTOCOL, "nonce": nonce,
    }).encode()


class ConfigTests(unittest.TestCase):
    def test_reads_shared_host_and_ports(self):
        self.assertEqual(responder.config(ENV), ("prometeo", 8443, 9443, 5354))
        self.assertEqual(
            responder.config({**ENV, "PROMETEO_DISCOVERY_PORT": "6000"}),
            ("prometeo", 8443, 9443, 6000),
        )

    def test_rejects_bad_origins_and_ports(self):
        for overrides in (
            {"PUBLIC_API_ORIGIN": "http://prometeo:8443"},
            {"PUBLIC_API_ORIGIN": "https://prometeo:8443/path"},
            {"REALTIME_PUBLIC_ORIGIN": "ws://prometeo:9443"},
            {"REALTIME_PUBLIC_ORIGIN": "wss://otro:9443"},
            {"PROMETEO_DISCOVERY_PORT": "0"},
            {"PROMETEO_DISCOVERY_PORT": "no"},
        ):
            with self.subTest(overrides=overrides):
                with self.assertRaises(ValueError):
                    responder.config({**ENV, **overrides})


class RequestTests(unittest.TestCase):
    def test_accepts_protocol_and_nonce(self):
        self.assertEqual(responder.parse_request(request()), "nonce-1234")

    def test_rejects_invalid_payloads(self):
        for data in (
            b"",
            b"not-json",
            b"[]",
            json.dumps({"protocol": "otro", "nonce": "nonce-1234"}).encode(),
            json.dumps({"protocol": responder.PROTOCOL}).encode(),
            json.dumps({"protocol": responder.PROTOCOL, "nonce": "corto"}).encode(),
            b"x" * (responder.MAX_DATAGRAM + 1),
        ):
            with self.subTest(data=data[:40]):
                self.assertIsNone(responder.parse_request(data))


class SourceTests(unittest.TestCase):
    def test_accepts_private_and_rejects_public(self):
        for value in ("192.168.1.20", "10.0.0.5", "172.16.4.2",
                      "169.254.3.4", "127.0.0.1", "100.64.0.9"):
            with self.subTest(value=value):
                self.assertTrue(responder.is_lan_source(value))
        for value in ("8.8.8.8", "1.1.1.1", "2001:db8::1", "no-ip"):
            with self.subTest(value=value):
                self.assertFalse(responder.is_lan_source(value))


class ReplyTests(unittest.TestCase):
    def test_reply_echoes_nonce_and_advertises_current_ip(self):
        payload = json.loads(responder.reply(
            "nonce-1234", "prometeo", 8443, 9443, "192.168.1.157"))
        self.assertEqual(payload, {
            "protocol": responder.PROTOCOL,
            "nonce": "nonce-1234",
            "host": "prometeo",
            "apiPort": 8443,
            "wssPort": 9443,
            "ip": "192.168.1.157",
        })

    def test_local_ip_uses_the_route_to_the_client(self):
        fake = mock.Mock()
        fake.getsockname.return_value = ("192.168.1.157", 12345)
        with mock.patch.object(responder.socket, "socket", return_value=fake):
            self.assertEqual(responder.local_ip_for("192.168.1.20"),
                             "192.168.1.157")
        fake.connect.assert_called_once_with(("192.168.1.20", 9))
        fake.close.assert_called_once_with()


class DatagramTests(unittest.TestCase):
    def test_valid_request_gets_a_reply(self):
        sock = mock.Mock()
        with mock.patch.object(responder, "local_ip_for",
                               return_value="192.168.1.157"):
            self.assertTrue(responder.handle_datagram(
                sock, request(), ("192.168.1.20", 5555),
                "prometeo", 8443, 9443))
        data, peer = sock.sendto.call_args.args
        self.assertEqual(peer, ("192.168.1.20", 5555))
        self.assertEqual(json.loads(data)["ip"], "192.168.1.157")

    def test_invalid_source_or_request_is_ignored(self):
        sock = mock.Mock()
        self.assertFalse(responder.handle_datagram(
            sock, request(), ("8.8.8.8", 5555), "prometeo", 8443, 9443))
        self.assertFalse(responder.handle_datagram(
            sock, b"bad", ("192.168.1.20", 5555), "prometeo", 8443, 9443))
        sock.sendto.assert_not_called()


if __name__ == "__main__":
    unittest.main()
