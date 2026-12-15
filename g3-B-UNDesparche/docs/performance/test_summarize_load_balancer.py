"""Regression tests for per-request HAProxy/JMeter evidence coverage."""

from __future__ import annotations

import contextlib
import csv
import io
import json
import sys
import tempfile
import unittest
import uuid
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import summarize_load_balancer  # noqa: E402


class LoadBalancerEvidenceTests(unittest.TestCase):
    sample_count = 9091
    start_ms = 1_767_225_600_000  # 2026-01-01T00:00:00Z

    def run_summary(self, log_count: int, *options: str, span_ms=300_000) -> tuple[int, dict]:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            jtl = root / "load.jtl"
            jmeter_log = root / "jmeter.log"
            haproxy_log = root / "haproxy.log"
            fields = ["timeStamp", "elapsed", "success", "responseCode", "allThreads", "URL"]
            request_ids = [str(uuid.UUID(int=index + 1)) for index in range(self.sample_count)]

            with jtl.open("w", encoding="utf-8", newline="") as handle:
                writer = csv.DictWriter(handle, fieldnames=fields)
                writer.writeheader()
                for index, request_id in enumerate(request_ids):
                    timestamp = self.start_ms + 20_000 + int(index * span_ms / self.sample_count)
                    writer.writerow(
                        {
                            "timeStamp": timestamp,
                            "elapsed": 20,
                            "success": "true",
                            "responseCode": "200",
                            "allThreads": 100,
                            "URL": f"http://gateway:8000/events/?_lb_request_id={request_id}",
                        }
                    )

            jmeter_log.write_text(
                f"Starting standalone test @ Jan 1, 2026 12:00:00 AM UTC ({self.start_ms})\n",
                encoding="utf-8",
            )
            log_lines = [
                "events-lb | server events_backend/events-1 is UP",
                "events-lb | server events_backend/events-2 is UP",
            ]
            for index, request_id in enumerate(request_ids[:log_count]):
                server = "events-1" if index % 2 == 0 else "events-2"
                log_lines.append(
                    "events-lb | 2026-01-01T00:00:20.020Z 127.0.0.1:1234 "
                    f"[01/Jan/2026:00:00:20.000] events_frontend events_backend/{server} "
                    "0/0/0/10/10 200 1000 - - ---- 1/1/0/0/0 0/0 "
                    f'"GET /events/?_lb_request_id={request_id} HTTP/1.1"'
                )
            haproxy_log.write_text("\n".join(log_lines), encoding="utf-8")

            arguments = [
                "summarize_load_balancer.py",
                "--jtl",
                str(jtl),
                "--jmeter-log",
                str(jmeter_log),
                "--haproxy-log",
                str(haproxy_log),
                "--mode",
                "two",
                *options,
            ]
            output = io.StringIO()
            with patch.object(sys, "argv", arguments), contextlib.redirect_stdout(output):
                exit_code = summarize_load_balancer.main()
            return exit_code, json.loads(output.getvalue())

    def test_compressed_run_fails_despite_correct_total(self):
        code, result = self.run_summary(self.sample_count, span_ms=100_000)
        self.assertEqual(code, 1)
        self.assertEqual(result["active_seconds"], 100)

    def test_target_rate_is_enforced(self):
        code, result = self.run_summary(self.sample_count, "--target-rps", "60")
        self.assertEqual(code, 1)
        self.assertFalse(result["criteria"]["rate within target tolerance"])

    def test_measurement_length_controls_end(self):
        code, result = self.run_summary(self.sample_count, "--measurement-seconds", "60")
        self.assertEqual(code, 0)
        self.assertEqual(result["active_seconds"], 60)
        self.assertEqual(result["requests"], 1819)

    def test_complete_correlated_access_logs_pass(self):
        exit_code, result = self.run_summary(self.sample_count)
        self.assertEqual(exit_code, 0)
        self.assertEqual(result["haproxy_log_coverage_percent"], 100.0)
        self.assertTrue(result["criteria"]["HAProxy logs cover the required share of measured samples"])
        self.assertEqual(result["files"]["jtl"], "load.jtl")
        self.assertTrue(all(Path(name).name == name for name in result["files"].values()))

    def test_two_access_lines_cannot_approve_nine_thousand_samples(self):
        exit_code, result = self.run_summary(2)
        self.assertEqual(exit_code, 1)
        self.assertEqual(result["haproxy_routed_requests"], 2)
        self.assertFalse(result["criteria"]["HAProxy logs cover the required share of measured samples"])


if __name__ == "__main__":
    unittest.main()
