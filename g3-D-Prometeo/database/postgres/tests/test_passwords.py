import base64
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from passwords import hash_password, verify_password


class PasswordTests(unittest.TestCase):
    def test_generated_hash_has_backend_parameters_and_random_salt(self):
        first, second = hash_password("admin"), hash_password("admin")
        self.assertNotEqual(first, second)
        parts = first.split("$")
        self.assertEqual(parts[:4], ["scrypt", "131072", "8", "1"])
        self.assertEqual(len(base64.b64decode(parts[4], validate=True)), 16)
        self.assertEqual(len(base64.b64decode(parts[5], validate=True)), 64)
        self.assertTrue(verify_password("admin", first))
        self.assertFalse(verify_password("incorrect", first))

    def test_malformed_or_unapproved_parameters_do_not_hash(self):
        for encoded in ("", "other$131072$8$1$a$b", "scrypt$999999999$8$1$a$b"):
            with self.subTest(encoded=encoded):
                self.assertFalse(verify_password("admin", encoded))

if __name__ == "__main__":
    unittest.main()
