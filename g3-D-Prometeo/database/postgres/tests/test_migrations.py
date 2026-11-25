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
        for domain in ("operation", "../identity", "", "unknown"):
            with self.subTest(domain=domain), patch("migrations.run_sql") as run:
                with self.assertRaises(ValueError):
                    migrate_domain({}, domain)
                run.assert_not_called()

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
