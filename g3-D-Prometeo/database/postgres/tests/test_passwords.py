import base64
import json
from pathlib import Path
import shutil
import subprocess
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from passwords import hash_password, verify_password
from seed_development import development_fixtures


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

    @unittest.skipUnless(shutil.which("node"), "Node no disponible para verificar backend origen")
    def test_both_fixtures_verify_in_actual_typescript_backend(self):
        fixtures = development_fixtures()
        self.assertEqual(
            [(item["username"], item["role"]) for item in fixtures],
            [("admin", "admin"), ("daguilastro", "waiter")],
        )
        backend = Path(__file__).resolve().parents[3] / "apps/cloud_api/domain/security/password.ts"
        program = """
const { readFileSync } = require('node:fs');
const { stripTypeScriptTypes } = require('node:module');
let input = '';
process.stdin.on('data', chunk => input += chunk);
process.stdin.on('end', async () => {
  const source = stripTypeScriptTypes(readFileSync(process.argv[1], 'utf8'));
  const { verifyPassword } = await import(
    'data:text/javascript;base64,' + Buffer.from(source).toString('base64'));
  const fixtures = JSON.parse(input);
  for (const [index, fixture] of fixtures.entries()) {
    const password = ['admin', '1234567890@Bc'][index];
    if (!await verifyPassword(password, fixture.password_hash)) process.exit(1);
    if (await verifyPassword('incorrect', fixture.password_hash)) process.exit(2);
  }
});
"""
        result = subprocess.run(
            ["node", "-e", program, str(backend)],
            input=json.dumps(fixtures), text=True, capture_output=True,
        )
        self.assertEqual(result.returncode, 0, result.stderr)


if __name__ == "__main__":
    unittest.main()
