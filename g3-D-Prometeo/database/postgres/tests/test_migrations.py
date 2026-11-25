from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from migrations import migration_files, migration_checksum


class MigrationTests(unittest.TestCase):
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
