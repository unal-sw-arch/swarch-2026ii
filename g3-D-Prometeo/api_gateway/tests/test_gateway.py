"""Aceptación del borde real NGINX, sin upstream simulado ni puertos del host."""
import http.client
from pathlib import Path
import ssl
import subprocess
import unittest


def ensure_upstream_hosts(names=("identity", "catalog", "operation", "reports")):
    """The config-test stage may predate an upstream; never touch runtime."""
    hosts = Path("/etc/hosts")
    try:
        text = hosts.read_text()
        missing = [name for name in names if f" {name}" not in text]
        if missing:
            with hosts.open("a") as stream:
                stream.write("\n127.0.0.1 " + " ".join(missing) + "\n")
    except OSError:
        # Read-only hosts files cannot be extended here; nginx -t reports it.
        pass


class GatewayTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        ensure_upstream_hosts()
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

    def test_identity_admin_preflight_and_boundaries(self):
        for path in ["/api/v1/identity/admin/employees",
                     "/api/v1/identity/health"]:
            status, headers, _ = self.request("OPTIONS", path, [
                ("Origin", "https://web.test:9443"),
            ])
            self.assertEqual(status, 204, path)
            self.assertEqual(headers["Access-Control-Allow-Methods"],
                             "GET, POST, PUT, PATCH, DELETE, OPTIONS")
            status, _, _ = self.request("OPTIONS", path, [("Origin", "https://evil.test")])
            self.assertEqual(status, 403)
        status, _, _ = self.request("GET", "/api/v1/identities")
        self.assertEqual(status, 404)

    def test_identity_admin_rejects_ambiguous_security_headers(self):
        for headers, code in [
            ([("DPoP", "one"), ("DPoP", "two")], "INVALID_DPOP_PROOF"),
            ([("Authorization", "DPoP one,DPoP two")], "INVALID_SESSION"),
            ([("X-Prometeo-Client", "admin"), ("X-Prometeo-Client", "operational")],
             "INVALID_SESSION"),
        ]:
            status, response_headers, body = self.request(
                "GET", "/api/v1/identity/admin/employees", headers)
            self.assertEqual(status, 401)
            self.assertEqual(body, ('{"error":"' + code + '"}').encode())
            self.assertEqual(response_headers["WWW-Authenticate"], "DPoP")

    def test_identity_admin_upstream_configuration(self):
        config = Path("/etc/nginx/conf.d/default.conf").read_text()
        self.assertIn("proxy_ssl_name identity;", config)
        self.assertIn("proxy_pass https://identity:8080/health;", config)
        self.assertIn("proxy_pass https://identity:8080;", config)

    def test_catalog_preflight_and_boundaries(self):
        for path in ["/api/v1/catalog", "/api/v1/catalog/admin/products/1",
                     "/api/v1/catalog/health"]:
            status, headers, _ = self.request("OPTIONS", path, [
                ("Origin", "https://web.test:9443"),
            ])
            self.assertEqual(status, 204, path)
            self.assertEqual(headers["Access-Control-Allow-Methods"],
                             "GET, POST, PUT, PATCH, DELETE, OPTIONS")
            status, _, _ = self.request("OPTIONS", path, [("Origin", "https://evil.test")])
            self.assertEqual(status, 403)
        status, _, _ = self.request("GET", "/api/v1/catalogue")
        self.assertEqual(status, 404)

    def test_catalog_rejects_ambiguous_security_headers(self):
        for headers, code in [
            ([("DPoP", "one"), ("DPoP", "two")], "INVALID_DPOP_PROOF"),
            ([("Authorization", "DPoP one,DPoP two")], "INVALID_SESSION"),
            ([("X-Prometeo-Client", "admin"), ("X-Prometeo-Client", "operational")],
             "INVALID_SESSION"),
        ]:
            status, response_headers, body = self.request(
                "GET", "/api/v1/catalog", headers)
            self.assertEqual(status, 401)
            self.assertEqual(body, ('{"error":"' + code + '"}').encode())
            self.assertEqual(response_headers["WWW-Authenticate"], "DPoP")
        status, _, _ = self.request("GET", "/api/v1/catalog", [
            ("Authorization", "DPoP one"), ("Authorization", "DPoP two"),
        ])
        self.assertEqual(status, 400)  # NGINX rejects duplicate Authorization at parsing.

    def test_catalog_upstream_configuration(self):
        config = Path("/etc/nginx/conf.d/default.conf").read_text()
        self.assertIn("proxy_ssl_name catalog;", config)
        self.assertIn("proxy_pass https://catalog:8080/health;", config)
        self.assertIn("proxy_pass https://catalog:8080;", config)

    def test_operation_preflight_and_boundaries(self):
        for path in ["/api/v1/operation/halls", "/api/v1/operation/halls/1/layout",
                     "/api/v1/operation/health"]:
            status, headers, _ = self.request("OPTIONS", path, [
                ("Origin", "https://web.test:9443"),
            ])
            self.assertEqual(status, 204, path)
            self.assertEqual(headers["Access-Control-Allow-Methods"],
                             "GET, POST, PUT, PATCH, DELETE, OPTIONS")
            status, headers, _ = self.request("OPTIONS", path, [("Origin", "https://evil.test")])
            self.assertEqual(status, 403)
            self.assertNotIn("Access-Control-Allow-Origin", headers)
        status, _, _ = self.request("GET", "/api/v1/operations")
        self.assertEqual(status, 404)

    def test_operation_rejects_ambiguous_security_headers(self):
        for headers, code in [
            ([("DPoP", "one"), ("DPoP", "two")], "INVALID_DPOP_PROOF"),
            ([("Authorization", "DPoP one,DPoP two")], "INVALID_SESSION"),
            ([("X-Prometeo-Client", "admin"), ("X-Prometeo-Client", "operational")],
             "INVALID_SESSION"),
        ]:
            status, response_headers, body = self.request(
                "GET", "/api/v1/operation/halls", headers)
            self.assertEqual(status, 401)
            self.assertEqual(body, ('{"error":"' + code + '"}').encode())
            self.assertEqual(response_headers["WWW-Authenticate"], "DPoP")
        status, _, _ = self.request("GET", "/api/v1/operation/halls", [
            ("Authorization", "DPoP one"), ("Authorization", "DPoP two"),
        ])
        self.assertEqual(status, 400)  # NGINX rejects duplicate Authorization at parsing.

    def test_operation_upstream_configuration(self):
        config = Path("/etc/nginx/conf.d/default.conf").read_text()
        self.assertIn("proxy_ssl_name operation;", config)
        self.assertIn("proxy_pass https://operation_pool/health;", config)
        self.assertIn("proxy_pass https://operation_pool;", config)
        self.assertNotIn("proxy_pass https://operation:8080", config)

    def test_operation_pool_balances_replicas(self):
        config = Path("/etc/nginx/conf.d/default.conf").read_text()
        pool = config.split("upstream operation_pool {", 1)[1].split("}", 1)[0]
        self.assertIn("least_conn;", pool)
        self.assertIn("zone operation_pool", pool)
        self.assertIn("server operation:8080 resolve max_fails=2 fail_timeout=10s;", pool)
        self.assertIn("resolver 127.0.0.11", config)
        # Un POST fallido no debe reenviarse a otra réplica.
        self.assertNotIn("non_idempotent", config)

    def test_reports_preflight_boundaries_and_upstream(self):
        for path in ["/api/v1/reports", "/api/v1/reports/summary",
                     "/api/v1/reports/sales", "/api/v1/reports/health"]:
            status, headers, _ = self.request("OPTIONS", path, [
                ("Origin", "https://web.test:9443"),
            ])
            self.assertEqual(status, 204, path)
            self.assertEqual(headers["Access-Control-Allow-Methods"],
                             "GET, POST, PUT, PATCH, DELETE, OPTIONS")
            status, _, _ = self.request("OPTIONS", path, [("Origin", "https://evil.test")])
            self.assertEqual(status, 403)
        status, _, _ = self.request("GET", "/api/v1/report")
        self.assertEqual(status, 404)
        config = Path("/etc/nginx/conf.d/default.conf").read_text()
        self.assertIn("proxy_ssl_name reports;", config)
        self.assertIn("proxy_pass https://reports_pool/health;", config)
        self.assertIn("proxy_pass https://reports_pool;", config)
        self.assertNotIn("proxy_pass https://reports:8080", config)

    def test_reports_pool_resolves_cold_spare(self):
        config = Path("/etc/nginx/conf.d/default.conf").read_text()
        pool = config.split("upstream reports_pool {", 1)[1].split("}", 1)[0]
        self.assertIn("zone reports_pool", pool)
        # El alias "reports" se vuelve a resolver: el repuesto entra sin reiniciar.
        self.assertIn("server reports:8080 resolve;", pool)

    def test_access_log_does_not_include_query_or_proof(self):
        self.request("GET", "/unknown?token=do-not-log-query",
                     [("DPoP", "do-not-log-proof"), ("Authorization", "do-not-log-auth")])
        log = Path("/var/log/nginx/safe_access.log").read_text()
        for secret in ["do-not-log-query", "do-not-log-proof", "do-not-log-auth"]:
            self.assertNotIn(secret, log)
        self.assertIn("/unknown", log)
        self.assertIn('"upstream":', log)


if __name__ == "__main__":
    unittest.main(verbosity=2)
