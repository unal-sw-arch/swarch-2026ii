"""Offline preflight behavior; generated fake CSVs are deleted, never JTL samples."""
import csv
from contextlib import redirect_stderr
import io
from pathlib import Path
import tempfile
import unittest

from run_jmeter import (DIRECTORY, HEADER, PreflightError, parser, validate_csv,
                        validate_origin, validate_timing)


class PreflightTests(unittest.TestCase):
    def test_argument_errors_do_not_echo_values(self):
        output = io.StringIO()
        with redirect_stderr(output), self.assertRaises(SystemExit):
            parser().parse_args(["-Jusers=OFFLINE_SENSITIVE_VALUE"])
        self.assertNotIn("OFFLINE_SENSITIVE_VALUE", output.getvalue())
        self.assertIn("INVALID_ARGUMENTS", output.getvalue())

    def test_approved_timing_and_smoke(self):
        validate_timing(500, 30, 180, 30)
        validate_timing(1, 0, 60, 0)

    def test_invalid_timing_fails_closed(self):
        for values in ((0, 30, 180, 30), (1, 30, 60, 30),
                       (1, 0, 0, 0), (1, -1, 60, 0)):
            with self.assertRaises(PreflightError):
                validate_timing(*values)

    def test_only_exact_https_origin(self):
        validate_origin("https://offline.invalid:8443")
        for value in ("http://offline.invalid", "https://offline.invalid/",
                      "https://offline.invalid?secret", "https://offline.invalid#",
                      "https://user:password@offline.invalid", "https://offline.invalid:0"):
            with self.assertRaises(PreflightError):
                validate_origin(value)

    def fixture(self, rows):
        temporary = tempfile.NamedTemporaryFile(mode="w", encoding="utf-8",
                                               newline="", dir=DIRECTORY, delete=False)
        path = Path(temporary.name)
        self.addCleanup(path.unlink)
        with temporary:
            writer = csv.writer(temporary)
            writer.writerow(HEADER)
            writer.writerows(rows)
        return path

    def rows(self):
        return [[f"offline_waiter_{index}", "offline-password-only", "1", "2", "2", "3"]
                for index in range(20)]

    def test_exact_twenty_and_repeated_products_permitted(self):
        validate_csv(self.fixture(self.rows()))

    def test_bad_csv_rejected_before_execution(self):
        for mutation in ("missing", "duplicate", "id", "password"):
            rows = self.rows()
            if mutation == "missing":
                rows.pop()
            elif mutation == "duplicate":
                rows[19] = rows[0]
            elif mutation == "id":
                rows[0][2] = "-1"
            else:
                rows[0][1] = ""
            with self.assertRaises(PreflightError):
                validate_csv(self.fixture(rows))


if __name__ == "__main__":
    unittest.main()
