import os
from pathlib import Path
import subprocess
import sys
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from configuration import ConfigurationError
from initialize import initialize
from psql_runner import PsqlError, run_sql
from seed_development import seed
from test_configuration import configured_environment


class CommandTests(unittest.TestCase):
    def test_initializer_help_never_requires_credentials_or_psql(self):
        script = Path(__file__).resolve().parents[1] / "initialize.py"
        result = subprocess.run(
            [sys.executable, "-B", str(script), "--help"],
            env={}, text=True, capture_output=True,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("usage:", result.stdout)

    def test_seed_cli_denies_production_and_missing_opt_in_before_psql(self):
        script = Path(__file__).resolve().parents[1] / "seed_development.py"
        for environment, arguments in (
            ({"PROMETEO_ENV": "production"}, ["--enable-development-fixtures"]),
            ({"PROMETEO_ENV": "development"}, []),
        ):
            with self.subTest(environment=environment):
                result = subprocess.run(
                    [sys.executable, "-B", str(script), *arguments],
                    env=environment, text=True, capture_output=True,
                )
                self.assertEqual(result.returncode, 1)
                self.assertIn("Semillas bloqueadas", result.stderr)
                self.assertEqual(result.stdout, "")

    def test_initializer_validates_all_roles_before_any_database_command(self):
        environment = configured_environment()
        environment["PGUSER"] = "bootstrap"
        del environment["PROMETEO_OPERATION_DB_PASSWORD"]
        with patch("initialize.run_sql") as run:
            with self.assertRaises(ConfigurationError):
                initialize(environment)
            run.assert_not_called()

    def test_initializer_rejects_bootstrap_account_as_service(self):
        environment = configured_environment()
        environment["PGUSER"] = environment["PROMETEO_IDENTITY_DB_USER"]
        with patch("initialize.run_sql") as run:
            with self.assertRaises(ConfigurationError):
                initialize(environment)
            run.assert_not_called()

    def test_initializer_runs_bootstrap_then_each_domain_security_and_migrations(self):
        environment = configured_environment()
        environment["PGUSER"] = "bootstrap"
        with patch("initialize.run_sql") as run, patch("migrations.run_sql", side_effect=run):
            initialize(environment)
        self.assertEqual(
            [(call.args[0].name, call.args[1]) for call in run.call_args_list],
            [
                ("bootstrap.sql", "postgres"),
                ("domain_permissions.sql", "prometeo_identity"),
                ("0001_users.sql", "prometeo_identity"),
                ("0002_dpop_replays.sql", "prometeo_identity"),
                ("0003_sessions.sql", "prometeo_identity"),
                ("domain_permissions.sql", "prometeo_catalog"),
                ("0001_catalog.sql", "prometeo_catalog"),
                ("0002_dpop_replays.sql", "prometeo_catalog"),
                ("0003_product_value_bigint.sql", "prometeo_catalog"),
                ("domain_permissions.sql", "prometeo_operation"),
                ("0001_operation_layout.sql", "prometeo_operation"),
                ("0002_dpop_replays.sql", "prometeo_operation"),
            ],
        )

    def test_seed_never_contacts_postgres_outside_development(self):
        environment = configured_environment()
        environment["PROMETEO_ENV"] = "production"
        with patch("seed_development.run_sql") as run:
            with self.assertRaises(ConfigurationError):
                seed(environment, enabled=True)
            run.assert_not_called()

    def test_seed_uses_each_domain_own_credentials(self):
        environment = configured_environment()
        environment["PROMETEO_ENV"] = "development"
        with patch("seed_development.run_sql") as run:
            seed(environment, enabled=True)
        calls = run.call_args_list
        self.assertEqual([call.args[1] for call in calls],
                         ["prometeo_identity", "prometeo_catalog"])
        for call, domain in zip(calls, ("identity", "catalog")):
            self.assertEqual(call.args[2]["PGUSER"], f"test_{domain}")
            self.assertEqual(call.args[2]["PGPASSWORD"], f"secret-{domain}")
            self.assertEqual(call.args[2]["PROMETEO_ENABLE_DEVELOPMENT_FIXTURES"], "1")

    def test_psql_uses_noninteractive_clean_session_without_password_arguments(self):
        script = Path(__file__).resolve().parents[1] / "sql/bootstrap.sql"
        environment = {"PGPASSWORD": "do-not-leak"}
        with patch("psql_runner.subprocess.run") as run:
            run.return_value = subprocess.CompletedProcess([], 0, "", "")
            run_sql(script, "postgres", environment)
        args, kwargs = run.call_args
        self.assertIn("-X", args[0])
        self.assertIn("--no-password", args[0])
        self.assertNotIn("do-not-leak", repr(args))
        self.assertEqual(kwargs["env"]["PGPASSWORD"], "do-not-leak")

    def test_psql_errors_never_repeat_sql_or_credentials(self):
        script = Path(__file__).resolve().parents[1] / "sql/bootstrap.sql"
        with patch("psql_runner.subprocess.run") as run:
            run.return_value = subprocess.CompletedProcess([], 1, "", "secret SQL password")
            with self.assertRaises(PsqlError) as caught:
                run_sql(script, "postgres", {})
        self.assertNotIn("secret", str(caught.exception))
        self.assertNotIn("password", str(caught.exception))


if __name__ == "__main__":
    unittest.main()
