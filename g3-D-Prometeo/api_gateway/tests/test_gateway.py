"""Aceptación del borde real NGINX, sin upstream simulado ni puertos del host."""
import http.client
from pathlib import Path
import ssl
import subprocess
import unittest


class GatewayTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        subprocess.run(["nginx", "-t"], check=True)
        subprocess.run(["nginx"], check=True)
        cls.context = ssl.create_default_context(cafile="/run/tls/ca.crt")

    @classmethod
    def tearDownClass(cls):
        subprocess.run(["nginx", "-s", "quit"], check=True)

    def request(self, method, path, headers=()):
        connection = http.client.HTTPSConnection("localhost", 443, context=self.context)
        connection.putrequest(method, path)
        for name, value in headers:
            connection.putheader(name, value)
        connection.endheaders()
        response = connection.getresponse()
        result = response.status, dict(response.getheaders()), response.read()
        connection.close()
        return result

    def test_config_has_verified_upstream(self):
        config = Path("/etc/nginx/conf.d/default.conf").read_text()
        self.assertIn("proxy_ssl_verify on;", config)
        self.assertIn("proxy_ssl_name identity;", config)
        self.assertIn("proxy_pass https://identity:8080;", config)

    def test_auth_preflight_allows_only_configured_origin(self):
        status, headers, _ = self.request("OPTIONS", "/api/v1/auth/login", [
            ("Origin", "https://web.test:9443"),
            ("Access-Control-Request-Method", "POST"),
            ("Access-Control-Request-Headers", "DPoP,Content-Type"),
        ])
        self.assertEqual(status, 204)
        self.assertEqual(headers["Access-Control-Allow-Origin"], "https://web.test:9443")
        self.assertIn("DPoP", headers["Access-Control-Allow-Headers"])
        self.assertIn("WWW-Authenticate", headers["Access-Control-Expose-Headers"])
        self.assertEqual(headers["Cache-Control"], "no-store")
        status, headers, _ = self.request("OPTIONS", "/api/v1/auth/session",
                                        [("Origin", "https://evil.test")])
        self.assertEqual(status, 403)
        self.assertNotIn("Access-Control-Allow-Origin", headers)

    def test_duplicate_dpop_rejected_before_upstream(self):
        for proof_headers in [
            [("DPoP", "proof-one"), ("DPoP", "proof-two")],
            [("DPoP", "proof-one,proof-two")],
        ]:
            status, headers, body = self.request(
                "POST", "/api/v1/auth/login", proof_headers)
            self.assertEqual(status, 401)
            self.assertEqual(body, b'{"error":"INVALID_DPOP_PROOF"}')
            self.assertEqual(headers["WWW-Authenticate"], "DPoP")
            self.assertEqual(headers["Cache-Control"], "no-store")

    def test_register_and_old_paths_are_not_available(self):
        for path in ["/api/v1/auth/register", "/register", "/api/login", "/"]:
            status, _, _ = self.request("POST", path)
            self.assertEqual(status, 404, path)

    def test_access_log_does_not_include_query_or_proof(self):
        self.request("GET", "/unknown?token=do-not-log-query",
                     [("DPoP", "do-not-log-proof"), ("Authorization", "do-not-log-auth")])
        log = Path("/var/log/nginx/safe_access.log").read_text()
        for secret in ["do-not-log-query", "do-not-log-proof", "do-not-log-auth"]:
            self.assertNotIn(secret, log)
        self.assertIn("/unknown", log)


if __name__ == "__main__":
    unittest.main(verbosity=2)
