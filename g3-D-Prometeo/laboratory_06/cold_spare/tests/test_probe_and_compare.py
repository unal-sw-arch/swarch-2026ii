"""Pruebas de la sonda de reportes y de la comparación de ventas, sin red ni Docker."""
from __future__ import annotations

import argparse
import io
import json
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import compare_sales  # noqa: E402
import reports_probe  # noqa: E402
from lab06_common import EventLog  # noqa: E402


class FakeClock:
    def __init__(self):
        self.now = 0.0

    def monotonic(self):
        return self.now

    def sleep(self, seconds):
        self.now += seconds


class ScriptedSession:
    def __init__(self, responses):
        self.responses = list(responses)
        self.paths = []

    def call(self, method, path):
        self.paths.append((method, path))
        value = self.responses.pop(0)
        if isinstance(value, Exception):
            raise value
        return value


def query_record(ts, ok):
    return {"ts": ts, "event": "query", "ok": ok}


class ProbeTests(unittest.TestCase):
    def test_summary_path(self):
        self.assertEqual(reports_probe.summary_path(3, "2026-12-14"),
                         "/api/v1/reports/summary?hallId=3&date=2026-12-14")

    def test_query_records_status_errors_and_transport_failures(self):
        session = ScriptedSession([(200, {}, {"orders": 1}),
                                   (502, {}, b"<html>"),
                                   ConnectionResetError()])
        first = reports_probe.query(session, "/p")
        self.assertEqual((first["status"], first["ok"], first["error"]), (200, True, None))
        second = reports_probe.query(session, "/p")
        self.assertEqual((second["status"], second["ok"]), (502, False))
        third = reports_probe.query(session, "/p")
        self.assertEqual((third["status"], third["error"], third["ok"]),
                         (None, "ConnectionResetError", False))

    def test_summarize_measures_outage_and_recovery(self):
        records = [
            query_record("2026-12-14T15:00:00.000Z", True),
            query_record("2026-12-14T15:00:01.000Z", False),
            query_record("2026-12-14T15:00:02.000Z", False),
            query_record("2026-12-14T15:00:19.500Z", True),
            query_record("2026-12-14T15:00:20.000Z", True),
        ]
        summary = reports_probe.summarize(records)
        self.assertEqual(summary["queries"], 5)
        self.assertEqual(summary["failed"], 2)
        self.assertEqual(summary["first_failure"], "2026-12-14T15:00:01.000Z")
        self.assertEqual(summary["first_success_after_failure"], "2026-12-14T15:00:19.500Z")
        self.assertEqual(summary["longest_outage_s"], 18.5)
        self.assertFalse(summary["unrecovered"])

    def test_summarize_flags_an_outage_that_never_recovers(self):
        summary = reports_probe.summarize([query_record("2026-12-14T15:00:00.000Z", True),
                                           query_record("2026-12-14T15:00:01.000Z", False)])
        self.assertTrue(summary["unrecovered"])
        self.assertIsNone(summary["first_success_after_failure"])

    def test_run_probe_stops_at_the_duration(self):
        clock = FakeClock()
        session = ScriptedSession([(200, {}, {})] * 3)
        log = EventLog(stream=io.StringIO())
        summary = reports_probe.run_probe(session, "/p", log, interval=1.0, duration=3.0,
                                          sleep=clock.sleep, monotonic=clock.monotonic)
        self.assertEqual(summary["queries"], 3)
        self.assertEqual(log.records[-1]["event"], "summary")


class FakeStackData:
    def __init__(self, closed, projected_by_round):
        self.closed = set(closed)
        self.rounds = list(projected_by_round)

    def closed_orders(self, start, end):
        return self.closed

    def projected_sales(self, start, end):
        return set(self.rounds.pop(0) if len(self.rounds) > 1 else self.rounds[0])

    def queue_depth(self):
        return {"messages": 0, "consumers": 1}


class CompareTests(unittest.TestCase):
    def test_timestamps_are_strict_utc_seconds(self):
        self.assertEqual(compare_sales.checked_timestamp("2026-12-14T15:00:00Z"),
                         "2026-12-14T15:00:00Z")
        for value in ("2026-12-14 15:00:00", "2026-12-14T15:00:00+00:00",
                      "2026-12-14T15:00:00Z'; DROP TABLE orders; --"):
            with self.assertRaises(argparse.ArgumentTypeError):
                compare_sales.checked_timestamp(value)

    def test_queries_use_the_closed_window(self):
        sql = compare_sales.postgres_sql("2026-12-14T15:00:00Z", "2026-12-14T15:10:00Z")
        self.assertIn("status='closed'", sql)
        self.assertIn("closed_at >= '2026-12-14T15:00:00Z'", sql)
        self.assertIn("closed_at < '2026-12-14T15:10:00Z'", sql)
        script = compare_sales.mongo_script("2026-12-14T15:00:00Z", "2026-12-14T15:10:00Z")
        self.assertIn(json.dumps({"$gte": "2026-12-14T15:00:00Z",
                                  "$lt": "2026-12-14T15:10:00Z"}), script)

    def test_parse_ids_ignores_blank_lines(self):
        self.assertEqual(compare_sales.parse_ids("3\n\n10\n"), {3, 10})

    def test_compare_reports_missing_and_unexpected_sales(self):
        result = compare_sales.compare({1, 2, 3}, {2, 3, 9})
        self.assertEqual(result["missing_in_reports"], [1])
        self.assertEqual(result["unexpected_in_reports"], [9])
        self.assertFalse(result["consistent"])

    def test_converge_waits_until_reports_catch_up(self):
        clock = FakeClock()
        log = EventLog(stream=io.StringIO())
        data = FakeStackData({1, 2, 3}, [{1}, {1, 2}, {1, 2, 3}])
        result = compare_sales.converge(data, "a", "b", log, wait=60, interval=5,
                                        sleep=clock.sleep, monotonic=clock.monotonic)
        self.assertTrue(result["consistent"])
        self.assertEqual(result["elapsed_s"], 10.0)
        self.assertEqual(len(log.records), 3)

    def test_converge_gives_up_after_the_wait(self):
        clock = FakeClock()
        log = EventLog(stream=io.StringIO())
        data = FakeStackData({1, 2}, [{1}])
        result = compare_sales.converge(data, "a", "b", log, wait=10, interval=5,
                                        sleep=clock.sleep, monotonic=clock.monotonic)
        self.assertFalse(result["consistent"])
        self.assertEqual(result["missing_in_reports"], [2])


class SummarizeRunsTests(unittest.TestCase):
    def write(self, directory, name, records):
        (directory / name).write_text("".join(json.dumps(record) + "\n" for record in records),
                                      encoding="utf-8")

    def test_measures_one_run(self):
        import tempfile
        import summarize_runs
        with tempfile.TemporaryDirectory() as temporary:
            run = Path(temporary) / "run-1"
            run.mkdir()
            self.write(run, "injection.jsonl", [
                {"ts": "2026-12-14T03:00:00.000Z", "event": "fault_injected"}])
            self.write(run, "monitor.jsonl", [
                {"ts": "2026-12-14T03:00:11.000Z", "event": "fault_detected"},
                {"ts": "2026-12-14T03:00:13.000Z", "event": "spare_activation_finished"},
                {"ts": "2026-12-14T03:00:15.000Z", "event": "restored"}])
            self.write(run, "probe.jsonl", [{
                "ts": "2026-12-14T03:01:00.000Z", "event": "summary", "queries": 80,
                "failed": 3, "first_success_after_failure": "2026-12-14T03:00:14.500Z",
                "longest_outage_s": 13.1}])
            self.write(run, "queue.jsonl", [
                {"event": "queue", "messages": 0}, {"event": "queue", "messages": 7},
                {"event": "queue", "messages": None}])
            self.write(run, "convergence.jsonl", [
                {"event": "comparison", "consistent": True, "elapsed_s": 2.1}])
            self.write(run, "compare.jsonl", [{"event": "comparison", "consistent": True,
                                               "sales_in_mongo": 150, "closed_in_postgres": 150}])
            (run / "load.out").write_text(
                "ciclos completos 150/150 en 50.5 s; respuestas "
                "{('crear', 201): 150, ('lote', 200): 150, ('cobrar', 200): 150}\n")
            row = summarize_runs.summarize(run)
            # El archivo único conserva las fuentes y da las mismas medidas.
            single = Path(temporary) / "run-1.txt"
            single.write_text(summarize_runs.bundle(summarize_runs.read_run(run)),
                              encoding="utf-8")
            self.assertEqual(summarize_runs.read_run(single), summarize_runs.read_run(run))
            self.assertEqual(summarize_runs.summarize(single), row)
            self.assertIn("=== injection.jsonl ===", single.read_text(encoding="utf-8"))
        self.assertEqual(row["detection_s"], 11.0)
        self.assertEqual(row["spare_running_s"], 13.0)
        self.assertEqual(row["first_200_s"], 14.5)
        self.assertEqual(row["failed_queries"], "3/80")
        self.assertEqual(row["max_queue"], 7)
        self.assertEqual(row["convergence_s"], 2.1)
        self.assertEqual(row["sales"], "150/150")
        self.assertEqual(row["load"], "150/150 ciclos")
        self.assertIn("| run-1 |", summarize_runs.markdown([row]))


if __name__ == "__main__":
    unittest.main(verbosity=2)
