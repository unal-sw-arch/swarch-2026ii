from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from migrations import migration_files, migration_checksum, migrate_domain

ROOT = Path(__file__).resolve().parents[1]


class MigrationTests(unittest.TestCase):
    def test_unapproved_domain_never_opens_connection(self):
        for domain in ("operations", "../identity", "", "unknown"):
            with self.subTest(domain=domain), patch("migrations.run_sql") as run:
                with self.assertRaises(ValueError):
                    migrate_domain({}, domain)
                run.assert_not_called()

    def test_approved_domains_migrate_only_their_own_database(self):
        for domain in ("identity", "catalog", "operation"):
            with self.subTest(domain=domain), patch("migrations.run_sql") as run:
                migrate_domain({}, domain)
                self.assertTrue(run.call_args_list)
                for call in run.call_args_list:
                    self.assertEqual(call.args[1], f"prometeo_{domain}")
                    self.assertEqual(
                        call.args[2]["PROMETEO_MIGRATION_DOMAIN"], domain,
                    )

    def test_operation_sequence_and_checksum_reach_the_runner(self):
        paths = migration_files(ROOT / "migrations/operation")
        with patch("migrations.run_sql") as run:
            migrate_domain({}, "operation")
        self.assertEqual(
            [(path.name, call.args[2]["PROMETEO_MIGRATION_VERSION"])
             for path, call in zip(paths, run.call_args_list)],
            [("0001_operation_layout.sql", "0001"), ("0002_dpop_replays.sql", "0002")],
        )
        for path, call in zip(paths, run.call_args_list):
            self.assertEqual(call.args[0], path)
            self.assertEqual(call.args[1], "prometeo_operation")
            self.assertEqual(
                call.args[2]["PROMETEO_MIGRATION_CHECKSUM"], migration_checksum(path),
            )
        self.assertIn("CREATE TABLE public.hall", run.call_args_list[0].kwargs["contents"])
        self.assertIn("CREATE TABLE public.dpop_replays", run.call_args_list[1].kwargs["contents"])

    def test_orders_numbered_migrations_and_checksum_changes_when_content_changes(self):
        with tempfile.TemporaryDirectory(dir="/tmp/opencode") as directory:
            root = Path(directory)
            second = root / "0002_dpop_replays.sql"
            second.write_text("SELECT 2;\n")
            first = root / "0001_users.sql"
            first.write_text("SELECT 1;\n")
            self.assertEqual(migration_files(root), [first, second])
            before = migration_checksum(first)
            first.write_text("SELECT 3;\n")
            self.assertNotEqual(migration_checksum(first), before)

    def test_refuses_duplicate_or_missing_versions_before_execution(self):
        for names in (("0001_a.sql", "0001_b.sql"), ("0002_only.sql",)):
            with self.subTest(names=names):
                with tempfile.TemporaryDirectory(dir="/tmp/opencode") as directory:
                    for name in names:
                        Path(directory, name).write_text("SELECT 1;\n")
                    with self.assertRaises(ValueError):
                        migration_files(Path(directory))

    def test_each_domain_has_its_own_consecutive_version_sequence(self):
        self.assertEqual(
            [path.name for path in migration_files(ROOT / "migrations/identity")],
            ["0001_users.sql", "0002_dpop_replays.sql", "0003_sessions.sql"],
        )
        self.assertEqual(
            [path.name for path in migration_files(ROOT / "migrations/catalog")],
            ["0001_catalog.sql", "0002_dpop_replays.sql", "0003_product_value_bigint.sql"],
        )
        self.assertEqual(
            [path.name for path in migration_files(ROOT / "migrations/operation")],
            ["0001_operation_layout.sql", "0002_dpop_replays.sql"],
        )
