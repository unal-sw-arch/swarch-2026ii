"""Existing backend scrypt wire format; no registration/password-policy decisions."""
import base64
import hashlib
import hmac
import secrets

N, R, P = 131072, 8, 1
SALT_LENGTH, KEY_LENGTH = 16, 64
MAX_MEMORY = 256 * 1024 * 1024


def derive(password, salt):
    return hashlib.scrypt(
        password.encode("utf-8"), salt=salt, n=N, r=R, p=P,
        dklen=KEY_LENGTH, maxmem=MAX_MEMORY,
    )


def hash_password(password):
    salt = secrets.token_bytes(SALT_LENGTH)
    key = derive(password, salt)
    return "$".join((
        "scrypt", str(N), str(R), str(P),
        base64.b64encode(salt).decode("ascii"),
        base64.b64encode(key).decode("ascii"),
    ))


def verify_password(password, encoded):
    try:
        algorithm, n, r, p, salt_text, key_text = encoded.split("$")
        if (algorithm, n, r, p) != ("scrypt", str(N), str(R), str(P)):
            return False
        salt = base64.b64decode(salt_text, validate=True)
        expected = base64.b64decode(key_text, validate=True)
        if len(salt) != SALT_LENGTH or len(expected) != KEY_LENGTH:
            return False
        return hmac.compare_digest(derive(password, salt), expected)
    except (ValueError, TypeError):
        return False
