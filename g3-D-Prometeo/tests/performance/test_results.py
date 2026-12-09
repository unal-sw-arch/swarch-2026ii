"""Synthetic, ephemeral CSV fixtures only: never evidence of real measurements."""
import csv
from pathlib import Path
import tempfile
import unittest

from result_validation import analyse_results, in_cohort, result_ok


class ResultsTests(unittest.TestCase):
    def fixture(self, rows, fields):
        handle = tempfile.NamedTemporaryFile(mode="w", newline="", suffix=".csv",
                                             dir="/tmp/opencode", delete=False)
        path = Path(handle.name)
        self.addCleanup(path.unlink)
        with handle:
            writer = csv.DictWriter(handle, fieldnames=fields)
            writer.writeheader()
            writer.writerows(rows)
        return path

    def baseline(self):
        samples = [
            dict(timeStamp=900000, elapsed=1, label="setup.login20", responseCode="200",
                 success="true", grpThreads=1, allThreads=1),
            dict(timeStamp=1010000, elapsed=1, label="load.create", responseCode="201",
                 success="true", grpThreads=1, allThreads=1),
            dict(timeStamp=1010010, elapsed=1, label="load.batch", responseCode="200",
                 success="true", grpThreads=1, allThreads=1),
            dict(timeStamp=1010020, elapsed=1, label="load.close", responseCode="200",
                 success="true", grpThreads=1, allThreads=1),
            dict(timeStamp=1060010, elapsed=1, label="teardown.memory", responseCode="200",
                 success="true", grpThreads=1, allThreads=1),
        ]
        phases = [
            dict(phase="load", start_ms=1000000, stable_start_ms=1000000,
                 end_ms=1060000, drain_end_ms=1060000, vu="", entered_ms="", exited_ms=""),
            dict(phase="load.vu", start_ms="", stable_start_ms="", end_ms="",
                 drain_end_ms="", vu=0, entered_ms=1000000, exited_ms=1060000),
        ]
        return samples, phases

    def evaluate(self, samples, phases):
        jtl = self.fixture(samples, list(samples[0]))
        metadata = self.fixture(phases, list(phases[0]))
        return analyse_results(jtl, metadata, users=1, warmup=0, rampup=0, duration=60)

    def test_clean_and_finalized(self):
        samples, phases = self.baseline()
        report = self.evaluate(samples, phases)
        self.assertTrue(report["valid"])
        self.assertEqual(report["errors"], 0)

    def test_invalid_numeric_and_thread_fields(self):
        for field, value in (("timeStamp", "NaN"), ("elapsed", "-1"),
                             ("grpThreads", "0"), ("allThreads", "-1")):
            samples, phases = self.baseline()
            samples[1][field] = value
            self.assertFalse(self.evaluate(samples, phases)["valid"])

    def test_concurrency_ceiling_allows_shutdown_artifact(self):
        # Real JMeter output: one final sample reports grpThreads=80, allThreads=79.
        samples, phases = self.baseline()
        samples[1].update(grpThreads=80, allThreads=79)
        vus = [dict(phase="load.vu", start_ms="", stable_start_ms="", end_ms="",
                    drain_end_ms="", vu=vu, entered_ms=1000000, exited_ms=1060000)
               for vu in range(100)]
        jtl = self.fixture(samples, list(samples[0]))
        metadata = self.fixture([phases[0], *vus], list(phases[0]))
        self.assertTrue(analyse_results(jtl, metadata, users=100, warmup=0,
                                        rampup=0, duration=60)["valid"])
        samples[1].update(grpThreads=100, allThreads=101)
        jtl = self.fixture(samples, list(samples[0]))
        self.assertFalse(analyse_results(jtl, metadata, users=100, warmup=0,
                                         rampup=0, duration=60)["valid"])

    def test_missing_late_or_early_vu_invalidates_without_moving_window(self):
        for field, value in (("entered_ms", 1000001), ("exited_ms", 1059999),
                             ("exited_ms", "")):
            samples, phases = self.baseline()
            phases[1][field] = value
            self.assertFalse(self.evaluate(samples, phases)["valid"])
        samples, phases = self.baseline()
        self.assertFalse(self.evaluate(samples, phases[:1])["valid"])

    def test_incoherent_or_unfinished_phases_rejected(self):
        for field, value in (("stable_start_ms", 999999), ("end_ms", 1060001),
                             ("drain_end_ms", "")):
            samples, phases = self.baseline()
            phases[0][field] = value
            self.assertFalse(self.evaluate(samples, phases)["valid"])

    def test_cohort_is_start_only_including_slow_drain_completion(self):
        self.assertTrue(in_cohort({"timeStamp": 1059999, "elapsed": 15000},
                                  start=1000000, end=1060000))
        self.assertFalse(in_cohort({"timeStamp": 1060000, "elapsed": 1},
                                   start=1000000, end=1060000))

    def test_slow_and_failed_drain_completions_remain_in_cohort(self):
        for successful in (True, False):
            samples, phases = self.baseline()
            samples[1].update(timeStamp=1059999, elapsed=15000,
                              responseCode="201" if successful else "503",
                              success="true" if successful else "false")
            # One slow final attempt; failed branches have no subsequent commands.
            samples = [samples[0], samples[1], samples[-1]]
            if successful:
                for index, step in enumerate(("batch", "close")):
                    samples.insert(-1, dict(timeStamp=1075000 + index * 10, elapsed=1,
                        label="load." + step, responseCode="200", success="true",
                        grpThreads=1, allThreads=1))
            phases[0]["drain_end_ms"] = phases[1]["exited_ms"] = 1075020
            samples[-1]["timeStamp"] = 1075030
            report = self.evaluate(samples, phases)
            self.assertTrue(report["valid"])
            self.assertEqual(report["cohort"], 1)
            self.assertEqual(report["cohort_errors"], 0 if successful else 1)
            self.assertEqual(report["completed_inside"], 0)

    def test_overload_is_analysable_but_not_a_clean_smoke(self):
        samples, phases = self.baseline()
        samples[2].update(responseCode="503", success="false")
        samples.pop(3)  # Failed batch must not be followed by close.
        report = self.evaluate(samples, phases)
        self.assertTrue(report["valid"])
        self.assertEqual(report["errors"], 1)
        jtl = self.fixture(samples, list(samples[0]))
        metadata = self.fixture(phases, list(phases[0]))
        self.assertFalse(result_ok(jtl, metadata, users=1, warmup=0, rampup=0, duration=60))


if __name__ == "__main__":
    unittest.main()
