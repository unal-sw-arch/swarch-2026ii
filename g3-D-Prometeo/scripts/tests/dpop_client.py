"""Independent integration client: OpenSSL signs; stdlib encodes JOSE and HTTP."""
import base64
import hashlib
import http.client
import json
from pathlib import Path
import secrets
import ssl
import subprocess
import time
from urllib.parse import urlsplit


def base64url(value):
    return base64.urlsafe_b64encode(value).decode("ascii").rstrip("=")


def decode_segment(value):
    return base64.urlsafe_b64decode(value + "=" * (-len(value) % 4))


def compact_json(value):
    return json.dumps(value, separators=(",", ":"), sort_keys=True).encode()


def openssl(*arguments, data=None):
    return subprocess.run(
        ["openssl", *map(str, arguments)], input=data, capture_output=True, check=True
    ).stdout


def raw_ecdsa(der):
    """Decode the two ASN.1 INTEGERs emitted by OpenSSL for P-256 signatures."""
    if len(der) < 8 or der[0] != 0x30 or der[1] != len(der) - 2:
        raise ValueError("unexpected OpenSSL ECDSA sequence")
    offset = 2
    parts = []
    for _ in range(2):
        if der[offset] != 2:
            raise ValueError("expected ECDSA integer")
        size = der[offset + 1]
        value = der[offset + 2:offset + 2 + size].lstrip(b"\0")
        if not value or len(value) > 32:
            raise ValueError("unexpected ECDSA integer width")
        parts.append(value.rjust(32, b"\0"))
        offset += 2 + size
    if offset != len(der):
        raise ValueError("unexpected ECDSA signature suffix")
    return b"".join(parts)


class Installation:
    def __init__(self, directory, name):
        self.key_file = Path(directory) / f"{name}.pem"
        openssl("genpkey", "-algorithm", "EC", "-pkeyopt", "ec_paramgen_curve:P-256",
                "-out", self.key_file)
        self.key_file.chmod(0o600)
        public = openssl("pkey", "-in", self.key_file, "-pubout", "-outform", "DER")
        prefix = bytes.fromhex("3059301306072a8648ce3d020106082a8648ce3d03010703420004")
        if not public.startswith(prefix) or len(public) != len(prefix) + 64:
            raise ValueError("unexpected P-256 SubjectPublicKeyInfo")
        self.jwk = {"kty": "EC", "crv": "P-256",
                    "x": base64url(public[-64:-32]), "y": base64url(public[-32:])}
        self.thumbprint = base64url(hashlib.sha256(compact_json(self.jwk)).digest())

    def proof(self, method, uri, token=None, *, claims=None, header=None):
        protected = {"alg": "ES256", "typ": "dpop+jwt", "jwk": self.jwk}
        protected.update(header or {})
        parsed = urlsplit(uri)
        target = f"{parsed.scheme}://{parsed.netloc}{parsed.path}"
        payload = {"jti": secrets.token_urlsafe(18), "iat": int(time.time()),
                   "htm": method, "htu": target}
        if token is not None:
            payload["ath"] = base64url(hashlib.sha256(token.encode("ascii")).digest())
        payload.update(claims or {})
        signing_input = base64url(compact_json(protected)) + "." + base64url(compact_json(payload))
        signature = openssl("dgst", "-sha256", "-sign", self.key_file,
                            data=signing_input.encode("ascii"))
        return signing_input + "." + base64url(raw_ecdsa(signature))


class IdentityClient:
    def __init__(self, origin, certificate):
        self.origin = origin.rstrip("/")
        parsed = urlsplit(self.origin)
        if parsed.scheme != "https" or not parsed.hostname or parsed.path:
            raise ValueError("an explicit HTTPS origin is required")
        self.host, self.port = parsed.hostname, parsed.port or 443
        self.context = ssl.create_default_context(cafile=str(certificate))

    def request(self, method, path, body=None, headers=None):
        connection = http.client.HTTPSConnection(
            self.host, self.port, timeout=15, context=self.context
        )
        outgoing = dict(headers or {})
        encoded = None
        if body is not None:
            encoded = json.dumps(body)
            outgoing["Content-Type"] = "application/json"
        try:
            connection.request(method, path, body=encoded, headers=outgoing)
            response = connection.getresponse()
            data = response.read()
            content = json.loads(data) if data and response.getheader(
                "Content-Type", ""
            ).startswith("application/json") else data
            return response.status, dict(response.getheaders()), content
        finally:
            connection.close()

    def login(self, installation, username, password, client):
        path = "/api/v1/auth/login"
        proof = installation.proof("POST", self.origin + path)
        return self.request("POST", path, {"username": username, "password": password,
                                         "client": client}, {"DPoP": proof})

    def session(self, installation, token, client, *, proof=None):
        path = "/api/v1/auth/session"
        return self.request("GET", path, headers={
            "Authorization": "DPoP " + token,
            "DPoP": proof or installation.proof("GET", self.origin + path, token),
            "X-Prometeo-Client": client,
        })


def resign_access_token(token, private_key, **claims):
    header, payload, _ = token.split(".")
    updated = json.loads(decode_segment(payload))
    updated.update(claims)
    signing_input = header + "." + base64url(compact_json(updated))
    signature = openssl("dgst", "-sha256", "-sign", private_key,
                        data=signing_input.encode("ascii"))
    return signing_input + "." + base64url(signature)
