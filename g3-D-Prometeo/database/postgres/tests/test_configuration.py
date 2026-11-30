from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from configuration import ConfigurationError, load_roles, require_development


def configured_environment():
    return {
        f"PROMETEO_{domain}_DB_{field}": value
        for domain in ("IDENTITY", "CATALOG", "OPERATION")
        for field, value in (
            ("USER", f"test_{domain.lower()}"),
            ("PASSWORD", f"secret-{domain.lower()}"),
        )
    }


class ConfigurationTests(unittest.TestCase):
    def test_requires_every_credential_without_exposing_secrets(self):
        for key in configured_environment():
            with self.subTest(key=key):
                environment = configured_environment()
                del environment[key]
                with self.assertRaises(ConfigurationError) as caught:
                    load_roles(environment)
                self.assertIn(key, str(caught.exception))
                self.assertNotIn("secret-", str(caught.exception))

    def test_maps_domains_to_fixed_database_names(self):
        roles = load_roles(configured_environment())
        self.assertEqual(
            [role.database for role in roles],
            ["prometeo_identity", "prometeo_catalog", "prometeo_operation"],
        )
        self.assertEqual(len({role.username for role in roles}), 3)

    def test_rejects_reused_accounts_passwords_and_privileged_names(self):
        for key, value in (
            ("PROMETEO_CATALOG_DB_USER", "test_identity"),
            ("PROMETEO_CATALOG_DB_PASSWORD", "secret-identity"),
            ("PROMETEO_IDENTITY_DB_USER", "postgres"),
            ("PROMETEO_IDENTITY_DB_USER", "pg_database_owner"),
            ("PROMETEO_IDENTITY_DB_USER", "a" * 64),
            ("PROMETEO_IDENTITY_DB_USER", 'role"; DROP DATABASE postgres;--'),
        ):
            with self.subTest(key=key, value=value):
                environment = configured_environment()
                environment[key] = value
                with self.assertRaises(ConfigurationError):
                    load_roles(environment)

    def test_reads_mounted_secret_without_trimming_password_spaces(self):
        environment = configured_environment()
        del environment["PROMETEO_IDENTITY_DB_PASSWORD"]
        with tempfile.TemporaryDirectory() as directory:
            secret = Path(directory) / "password"
            secret.write_text(" spaces and 'quotes' \n", encoding="utf-8")
            environment["PROMETEO_IDENTITY_DB_PASSWORD_FILE"] = str(secret)
            self.assertEqual(load_roles(environment)[0].password, " spaces and 'quotes' ")

    def test_rejects_ambiguous_password_sources(self):
        environment = configured_environment()
        environment["PROMETEO_IDENTITY_DB_PASSWORD_FILE"] = "/not/read"
        with self.assertRaises(ConfigurationError):
            load_roles(environment)

    def test_requires_both_explicit_opt_in_and_exact_development_environment(self):
        for environment in ({}, {"PROMETEO_ENV": "production"}, {"PROMETEO_ENV": "test"}):
            with self.subTest(environment=environment):
                with self.assertRaises(ConfigurationError):
                    require_development(environment, enabled=True)
        with self.assertRaises(ConfigurationError):
            require_development({"PROMETEO_ENV": "development"}, enabled=False)
        require_development({"PROMETEO_ENV": "development"}, enabled=True)


if __name__ == "__main__":
    unittest.main()
