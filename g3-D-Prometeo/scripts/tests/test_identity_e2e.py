"""Opt-in tests against a disposable local identity stack, never production."""
import json
import os
from pathlib import Path
import tempfile
import time
import unittest

from dpop_client import (
    IdentityClient, Installation, decode_segment, openssl, resign_access_token,
)


@unittest.skipUnless(os.environ.get("PROMETEO_IDENTITY_E2E") == "1",
                     "requires explicit opt-in and a new development stack")
class IdentityEndToEndTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        retained = os.environ.get("IDENTITY_TEST_EVIDENCE_DIR")
        if retained:
            from types import SimpleNamespace
            directory = Path(retained) / "python-e2e"
            directory.mkdir(mode=0o700)
            cls.temporary = SimpleNamespace(name=str(directory))
        else:
            cls.temporary = tempfile.TemporaryDirectory(prefix="identity-e2e-", dir="/tmp/opencode")
            cls.addClassCleanup(cls.temporary.cleanup)
        cls.client = IdentityClient(os.environ["IDENTITY_TEST_ORIGIN"],
                                    os.environ["IDENTITY_TEST_CA"])
        cls.issuer_key = Path(os.environ["IDENTITY_TEST_JWT_PRIVATE_KEY"])
        cls.first = Installation(cls.temporary.name, "first")
        cls.second = Installation(cls.temporary.name, "second")
        status, _, body = cls.client.login(cls.first, "admin", "admin", "admin")
        if status != 200:
            raise RuntimeError(f"fixture login failed with status {status}")
        cls.token = body["token"]

    def assert_rejected(self, result):
        self.assertIn(result[0], (401, 403))

    def test_both_accounts_and_role_exclusivity(self):
        for username, password, client, role in (
            ("admin", "admin", "admin", "admin"),
            ("daguilastro", "1234567890@Bc", "operational", "waiter"),
        ):
            status, headers, body = self.client.login(self.first, username, password, client)
            self.assertEqual(status, 200)
            self.assertEqual(body["user"]["role"], role)
            self.assertEqual(body["token_type"], "DPoP")
            self.assertIn("no-store", headers.get("Cache-Control", ""))
            other = "operational" if client == "admin" else "admin"
            self.assertEqual(self.client.login(self.first, username, password, other)[0], 403)
        self.assertEqual(self.client.login(self.first, "admin", "incorrect", "admin")[0], 401)

    def test_access_signature_and_fixed_twelve_hours(self):
        protected, payload, signature = self.token.split(".")
        header, claims = map(lambda part: json.loads(decode_segment(part)), (protected, payload))
        self.assertEqual(header["alg"], "RS256")
        self.assertEqual(claims["exp"] - claims["iat"], 43200)
        self.assertEqual(claims["cnf"]["jkt"], self.first.thumbprint)
        self.assertEqual(len(claims["sid"]), 43)
        self.assertEqual(len(decode_segment(claims["sid"])), 32)
        public = Path(self.temporary.name) / "issuer-public.pem"
        signed = Path(self.temporary.name) / "access-signature.bin"
        public.write_bytes(openssl("pkey", "-in", self.issuer_key, "-pubout"))
        signed.write_bytes(decode_segment(signature))
        verified = openssl("dgst", "-sha256", "-verify", public, "-signature", signed,
                           data=f"{protected}.{payload}".encode("ascii"))
        self.assertIn(b"Verified OK", verified)

    def test_session_restores_on_original_installation(self):
        status, _, body = self.client.session(self.first, self.token, "admin")
        self.assertEqual(status, 200)
        self.assertEqual(body["user"]["username"], "admin")

    def test_another_installation_cannot_use_copied_token(self):
        self.assert_rejected(self.client.session(self.second, self.token, "admin"))
        self.assert_rejected(self.client.request("GET", "/api/v1/auth/session", headers={
            "Authorization": "DPoP " + self.token, "X-Prometeo-Client": "admin",
        }))

    def test_replay_of_identical_proof_is_rejected(self):
        proof = self.first.proof("GET", self.client.origin + "/api/v1/auth/session", self.token)
        self.assertEqual(self.client.session(self.first, self.token, "admin", proof=proof)[0], 200)
        self.assert_rejected(self.client.session(self.first, self.token, "admin", proof=proof))

    def test_proof_cannot_change_method_uri_time_or_token_hash(self):
        for changes in (
            {"htm": "POST"}, {"htu": self.client.origin + "/api/v1/auth/logout"},
            {"iat": int(time.time()) - 3600}, {"iat": int(time.time()) + 3600},
            {"ath": "wrong"},
        ):
            with self.subTest(changes=changes):
                proof = self.first.proof("GET", self.client.origin + "/api/v1/auth/session",
                                         self.token, claims=changes)
                self.assert_rejected(self.client.session(self.first, self.token, "admin", proof=proof))

    def test_private_jwk_and_changed_signature_are_rejected(self):
        jwk = dict(self.first.jwk, d="AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA")
        proof = self.first.proof("GET", self.client.origin + "/api/v1/auth/session",
                                 self.token, header={"jwk": jwk})
        self.assert_rejected(self.client.session(self.first, self.token, "admin", proof=proof))
        proof = self.first.proof("GET", self.client.origin + "/api/v1/auth/session", self.token)
        parts = proof.split(".")
        parts[2] = ("A" if parts[2][0] != "A" else "B") + parts[2][1:]
        self.assert_rejected(self.client.session(self.first, self.token, "admin",
                                                 proof=".".join(parts)))

    def test_expired_wrong_issuer_wrong_audience_are_rejected(self):
        now = int(time.time())
        for claims in (
            {"exp": now - 1, "iat": now - 43201},
            {"iss": "different-issuer"}, {"aud": "operational"},
        ):
            with self.subTest(claims=claims):
                token = resign_access_token(self.token, self.issuer_key, **claims)
                self.assert_rejected(self.client.session(self.first, token, "admin"))

    def test_bearer_downgrade_and_cross_client_are_rejected(self):
        proof = self.first.proof("GET", self.client.origin + "/api/v1/auth/session", self.token)
        self.assert_rejected(self.client.request("GET", "/api/v1/auth/session", headers={
            "Authorization": "Bearer " + self.token, "DPoP": proof, "X-Prometeo-Client": "admin",
        }))
        self.assert_rejected(self.client.session(self.first, self.token, "operational"))

    def test_two_installations_can_login_independently(self):
        status, _, body = self.client.login(self.second, "admin", "admin", "admin")
        self.assertEqual(status, 200)
        self.assertNotEqual(body["token"], self.token)
        self.assertEqual(self.client.session(self.first, self.token, "admin")[0], 200)
        self.assertEqual(self.client.session(self.second, body["token"], "admin")[0], 200)

    def test_logout_is_authenticated_and_registration_is_absent(self):
        status, _, login = self.client.login(self.first, "admin", "admin", "admin")
        self.assertEqual(status, 200)
        token = login["token"]
        path = "/api/v1/auth/logout"
        status, _, _ = self.client.request("POST", path, headers={
            "Authorization": "DPoP " + token,
            "DPoP": self.first.proof("POST", self.client.origin + path, token),
            "X-Prometeo-Client": "admin",
        })
        self.assertEqual(status, 204)
        self.assertEqual(self.client.session(self.first, token, "admin")[0], 401)
        self.assertEqual(self.client.request("POST", "/api/v1/auth/register", {})[0], 404)

    def test_logout_revokes_only_one_persisted_session(self):
        tokens = []
        for installation in (self.first, self.second):
            status, _, body = self.client.login(installation, "admin", "admin", "admin")
            self.assertEqual(status, 200)
            tokens.append(body["token"])
        claims = [json.loads(decode_segment(token.split(".")[1])) for token in tokens]
        self.assertNotEqual(claims[0]["sid"], claims[1]["sid"])
        for installation, token in zip((self.first, self.second), tokens):
            self.assertEqual(self.client.session(installation, token, "admin")[0], 200)
        path = "/api/v1/auth/logout"
        for expected in (204, 401):
            self.assertEqual(self.client.request("POST", path, headers={
                "Authorization": "DPoP " + tokens[0],
                "DPoP": self.first.proof("POST", self.client.origin + path, tokens[0]),
                "X-Prometeo-Client": "admin",
            })[0], expected)
        self.assertEqual(self.client.session(self.first, tokens[0], "admin")[0], 401)
        self.assertEqual(self.client.session(self.second, tokens[1], "admin")[0], 200)

    def test_signed_token_without_sid_is_rejected(self):
        from dpop_client import base64url, compact_json
        header, payload, _ = self.token.split(".")
        claims = json.loads(decode_segment(payload))
        del claims["sid"]
        signed = header + "." + base64url(compact_json(claims))
        token = signed + "." + base64url(openssl(
            "dgst", "-sha256", "-sign", self.issuer_key, data=signed.encode("ascii")))
        status, _, body = self.client.session(self.first, token, "admin")
        self.assertEqual((status, body), (401, {"error": "INVALID_SESSION"}))
        path = "/api/v1/auth/logout"
        status, _, body = self.client.request("POST", path, headers={
            "Authorization": "DPoP " + token,
            "DPoP": self.first.proof("POST", self.client.origin + path, token),
            "X-Prometeo-Client": "admin",
        })
        self.assertEqual((status, body), (401, {"error": "INVALID_SESSION"}))

    def test_health_and_public_jwks(self):
        self.assertEqual(self.client.request("GET", "/health")[0], 200)
        status, _, body = self.client.request("GET", "/.well-known/jwks.json")
        self.assertEqual(status, 200)
        self.assertEqual(len(body["keys"]), 1)
        self.assertEqual(body["keys"][0]["kty"], "RSA")
        for private_component in ("d", "p", "q", "dp", "dq", "qi"):
            self.assertNotIn(private_component, body["keys"][0])


if __name__ == "__main__":
    unittest.main()
