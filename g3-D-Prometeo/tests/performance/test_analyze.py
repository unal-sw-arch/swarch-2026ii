"""Synthetic, ephemeral fixtures only: this is not evidence of real measurements.

Every CSV/JTL/metadata/result file is generated under ``/tmp/opencode`` and
removed with ``addCleanup``. No network, JMeter, Docker or real data is used.
"""
import csv
from collections import Counter
from pathlib import Path
import shutil
import tempfile
import unittest
import xml.etree.ElementTree as ET

from analyze import (Metrics, Run, Samples, analyze, find_knee, ladder,
                     percentile_95, plot, read_runs, summarize, write_tables)
from result_validation import JTL_FIELDS, PHASE_FIELDS

RUN_FIELDS = ["phase", "users", "jtl", "phase_metadata", "peak_generator_cpu_pct"]


class AnalyzeTests(unittest.TestCase):
    def directory(self):
        folder = Path(tempfile.mkdtemp(dir="/tmp/opencode"))
        self.addCleanup(shutil.rmtree, folder)
        return folder

    def write_csv(self, path, fieldnames, rows):
        with path.open("w", encoding="utf-8", newline="") as stream:
            writer = csv.DictWriter(stream, fieldnames=fieldnames)
            writer.writeheader()
            writer.writerows(rows)
        return path

    def manifest(self, folder, rows):
        return self.write_csv(folder / "manifest.csv", RUN_FIELDS, rows)

    def touch(self, folder, name):
        path = folder / name
        path.write_text("", encoding="utf-8")
        return path

    def sample(self, timestamp, elapsed, label, code, success="true"):
        return dict(timeStamp=timestamp, elapsed=elapsed, label=label,
                    responseCode=code, success=success, grpThreads=1, allThreads=1)

    def evidence(self, users, load, phase="before", cpu=0.0):
        folder = self.directory()
        samples = [self.sample(900000, 1, "setup.login20", "200")]
        for index, step in enumerate(("create", "batch", "close")):
            samples.append(self.sample(1_000_000 + index, 1, f"warmup.{step}",
                                       "201" if step == "create" else "200"))
        for index, row in enumerate(load):
            samples.append(self.sample(1_060_000 + index * 100, row["elapsed"],
                                       row["label"], row["responseCode"],
                                       row.get("success", "true")))
        samples.append(self.sample(1_180_001, 1, "teardown.memory", "200"))

        phases = [
            dict(phase="warmup", start_ms=1_000_000, stable_start_ms=1_000_000,
                 end_ms=1_030_000, drain_end_ms=1_030_000, vu="", entered_ms="",
                 exited_ms=""),
            dict(phase="load", start_ms=1_030_000, stable_start_ms=1_060_000,
                 end_ms=1_180_000, drain_end_ms=1_180_000, vu="", entered_ms="",
                 exited_ms=""),
            dict(phase="warmup.vu", start_ms="", stable_start_ms="", end_ms="",
                 drain_end_ms="", vu=0, entered_ms=1_000_000, exited_ms=1_030_000),
        ]
        phases.extend(dict(phase="load.vu", start_ms="", stable_start_ms="", end_ms="",
                           drain_end_ms="", vu=vu, entered_ms=1_030_000,
                           exited_ms=1_180_000) for vu in range(users))

        jtl = self.write_csv(folder / "run.jtl", JTL_FIELDS, samples)
        metadata = self.write_csv(folder / "phases.csv", PHASE_FIELDS, phases)
        return Run(phase, users, jtl, metadata, cpu)

    def clean_load(self, first=100):
        return [
            dict(label="load.create", elapsed=first, responseCode="201"),
            dict(label="load.batch", elapsed=first + 100, responseCode="200"),
            dict(label="load.close", elapsed=first + 200, responseCode="200"),
        ]

    def metrics(self, *, runs=1, requests=0, successes=0, average_ms=None,
                p95_ms=None, throughput=0.0, error_pct=0.0, errors=None):
        return Metrics(runs=runs, requests=requests, successes=successes,
                       average_ms=average_ms, p95_ms=p95_ms, throughput=throughput,
                       error_pct=error_pct, errors=errors or Counter())

    def test_read_runs_accepts_valid_manifest(self):
        folder = self.directory()
        for name in ("one.jtl", "one-phases.csv", "two.jtl", "two-phases.csv"):
            self.touch(folder, name)
        path = self.manifest(folder, [
            dict(phase="before", users="10", jtl="one.jtl",
                 phase_metadata="one-phases.csv", peak_generator_cpu_pct="40.5"),
            dict(phase="after", users="50", jtl="two.jtl",
                 phase_metadata="two-phases.csv", peak_generator_cpu_pct="70"),
        ])

        runs = read_runs(path)

        self.assertEqual(len(runs), 2)
        self.assertEqual((runs[0].phase, runs[0].users, runs[0].peak_generator_cpu_pct),
                         ("before", 10, 40.5))
        self.assertEqual(runs[0].jtl, (folder / "one.jtl").resolve())
        self.assertEqual(runs[0].phase_metadata, (folder / "one-phases.csv").resolve())
        self.assertEqual((runs[1].phase, runs[1].users), ("after", 50))

    def test_read_runs_rejects_missing_or_repeated_columns(self):
        folder = self.directory()
        cases = {
            "missing": ",".join(RUN_FIELDS[:-1]),
            "repeated": ",".join(RUN_FIELDS + ["jtl"]),
        }
        for name, header in cases.items():
            with self.subTest(name):
                path = folder / f"{name}.csv"
                path.write_text(header + "\n", encoding="utf-8")
                with self.assertRaisesRegex(ValueError,
                                            "faltan columnas|columnas repetidas"):
                    read_runs(path)

    def test_read_runs_rejects_invalid_row_values(self):
        folder = self.directory()
        self.touch(folder, "run.jtl")
        self.touch(folder, "phases.csv")
        base = dict(phase="before", users="10", jtl="run.jtl",
                    phase_metadata="phases.csv", peak_generator_cpu_pct="50")
        cases = {
            "unknown_phase": dict(phase="during"),
            "zero_users": dict(users="0"),
            "negative_users": dict(users="-3"),
            "cpu_above_range": dict(peak_generator_cpu_pct="100.1"),
            "cpu_below_range": dict(peak_generator_cpu_pct="-0.1"),
            "empty_jtl": dict(jtl=""),
            "blank_metadata": dict(phase_metadata="   "),
        }
        for name, change in cases.items():
            with self.subTest(name):
                path = self.manifest(folder, [dict(base, **change)])
                with self.assertRaisesRegex(ValueError, "fila 2"):
                    read_runs(path)

    def test_read_runs_rejects_duplicate_evidence(self):
        folder = self.directory()
        for name in ("run.jtl", "one.csv", "two.csv"):
            self.touch(folder, name)
        cases = {
            "same_file_twice": [
                dict(phase="before", users="10", jtl="run.jtl",
                     phase_metadata="one.csv", peak_generator_cpu_pct="10"),
                dict(phase="after", users="10", jtl="run.jtl",
                     phase_metadata="two.csv", peak_generator_cpu_pct="10"),
            ],
            "jtl_is_metadata": [
                dict(phase="before", users="10", jtl="run.jtl",
                     phase_metadata="run.jtl", peak_generator_cpu_pct="10"),
            ],
        }
        for name, rows in cases.items():
            with self.subTest(name):
                path = self.manifest(folder, rows)
                with self.assertRaisesRegex(ValueError, "más de una vez"):
                    read_runs(path)

    def test_read_runs_rejects_manifest_without_rows(self):
        folder = self.directory()
        path = self.manifest(folder, [])
        with self.assertRaisesRegex(ValueError, "no contiene corridas"):
            read_runs(path)

    def test_analyze_discards_hot_generator_and_pools_valid_repetitions(self):
        first = self.clean_load(100)
        first.append(dict(label="load.create", elapsed=400, responseCode="201"))
        first.append(dict(label="load.batch", elapsed=500, responseCode="503",
                          success="false"))
        second = self.clean_load(500)
        second.append(dict(label="load.create", elapsed=800, responseCode="201"))
        second.append(dict(label="load.batch", elapsed=900, responseCode="CLIENT_TIMEOUT",
                           success="false"))
        runs = [
            self.evidence(10, first, cpu=60),
            self.evidence(10, second, cpu=50),
            self.evidence(10, self.clean_load(100), cpu=80),
        ]

        metrics, rejected = analyze(runs)

        self.assertEqual(set(metrics), {("before", 10)})
        self.assertEqual(rejected, Counter({("before", 10): 1}))
        item = metrics[("before", 10)]
        self.assertEqual(item.runs, 2)
        self.assertEqual((item.successes, item.requests), (8, 10))
        self.assertAlmostEqual(item.average_ms, 450.0)
        self.assertEqual(item.p95_ms, 800)
        self.assertAlmostEqual(item.throughput, 8 / 240)
        self.assertAlmostEqual(item.error_pct, 20.0)
        self.assertEqual(item.errors, Counter({"HTTP 503": 1, "Timeout": 1}))

    def test_summarize_reports_known_average_p95_throughput_and_errors(self):
        samples = Samples(durations=Counter({100: 3, 200: 1}),
                          errors=Counter({"HTTP 503": 1, "Timeout": 1}))

        item = summarize(samples, 2)

        self.assertEqual((item.runs, item.requests, item.successes), (2, 6, 4))
        self.assertAlmostEqual(item.average_ms, 125.0)
        self.assertEqual(item.p95_ms, 200)
        self.assertAlmostEqual(item.throughput, 4 / (2 * 120))
        self.assertAlmostEqual(item.error_pct, 100 * 2 / 6)
        self.assertEqual(item.errors, Counter({"HTTP 503": 1, "Timeout": 1}))

    def test_summarize_without_successes_leaves_average_and_p95_empty(self):
        samples = Samples(errors=Counter({"Timeout": 2}))

        item = summarize(samples, 1)

        self.assertEqual((item.successes, item.requests), (0, 2))
        self.assertIsNone(item.average_ms)
        self.assertIsNone(item.p95_ms)
        self.assertEqual(item.throughput, 0.0)
        self.assertAlmostEqual(item.error_pct, 100.0)

    def test_percentile_95_uses_nearest_rank_on_known_durations(self):
        self.assertEqual(percentile_95(Counter({10: 50, 20: 50}), 100), 20)
        self.assertEqual(percentile_95(Counter({100: 3, 200: 1}), 4), 200)
        self.assertIsNone(percentile_95(Counter(), 0))

    def test_ladder_uses_only_measured_levels(self):
        runs = [Run("before", users, Path("x.jtl"), Path("x.csv"), 0)
                for users in (1, 50, 200, 500)]

        self.assertEqual(ladder(runs), [1, 50, 200, 500])

    def test_four_level_ladder_can_locate_a_knee(self):
        series = {
            1: self.metrics(successes=120, p95_ms=100),
            50: self.metrics(successes=1440, p95_ms=110),
            200: self.metrics(successes=1500, p95_ms=200),
            500: self.metrics(successes=1600, p95_ms=400),
        }

        interval, _ = find_knee(series, [1, 50, 200, 500])

        self.assertEqual(interval, (50, 200))

    def test_find_knee_detects_latency_wall_between_growing_levels(self):
        series = {
            1: self.metrics(successes=100, p95_ms=100),
            10: self.metrics(successes=105, p95_ms=200),
        }

        interval, reason = find_knee(series, [1, 10])

        self.assertEqual(interval, (1, 10))
        self.assertIn("menos de 10 %", reason)
        self.assertIn("más de 50 %", reason)

    def test_find_knee_stops_when_errors_exceed_one_percent(self):
        series = {
            1: self.metrics(successes=100, p95_ms=100),
            10: self.metrics(successes=200, p95_ms=100, error_pct=2.0),
        }
        self.assertEqual(find_knee(series, [1, 10]),
                         ((1, 10), "los errores superan 1 %"))

        early = {1: self.metrics(successes=100, p95_ms=100, error_pct=5.0)}
        interval, reason = find_knee(early, [1, 10])
        self.assertIsNone(interval)
        self.assertIn("sin intervalo inferior", reason)

    def test_find_knee_reports_unverifiable_interval_when_a_level_is_missing(self):
        series = {
            1: self.metrics(successes=100, p95_ms=100),
            25: self.metrics(successes=110, p95_ms=400),
        }

        interval, reason = find_knee(series, [1, 10, 25])

        self.assertIsNone(interval)
        self.assertIn("faltan datos válidos en 10 usuarios", reason)

    def test_find_knee_reports_no_knee_without_a_wall(self):
        series = {
            1: self.metrics(successes=100, p95_ms=100),
            10: self.metrics(successes=300, p95_ms=120),
        }

        interval, reason = find_knee(series, [1, 10])

        self.assertIsNone(interval)
        self.assertIn("no encierran una rodilla", reason)

    def test_write_tables_and_plot_emit_expected_artifacts_and_series(self):
        folder = self.directory()
        before_one = self.metrics(runs=1, requests=120, successes=100,
                                  average_ms=25.0, p95_ms=80,
                                  throughput=100 / 120, error_pct=0.0)
        before_ten = self.metrics(runs=1, requests=120, successes=90,
                                  average_ms=60.0, p95_ms=240,
                                  throughput=90 / 120, error_pct=1.5,
                                  errors=Counter({"HTTP 503": 2}))
        after_one = self.metrics(runs=1, requests=120, successes=110,
                                 average_ms=20.0, p95_ms=60,
                                 throughput=110 / 120, error_pct=0.0)
        after_ten = self.metrics(runs=1, requests=120, successes=95,
                                 average_ms=55.0, p95_ms=210,
                                 throughput=95 / 120, error_pct=1.0,
                                 errors=Counter({"Timeout": 1}))
        metrics = {
            ("before", 1): before_one,
            ("before", 10): before_ten,
            ("after", 1): after_one,
            ("after", 10): after_ten,
        }
        series = {
            "before": {1: before_one, 10: before_ten},
            "after": {1: after_one, 10: after_ten},
        }
        knees = {"before": ((1, 10), "los errores superan 1 %"),
                 "after": (None, "sin rodilla")}
        rejected = Counter({("before", 50): 1})

        write_tables(folder, metrics, rejected, series, knees, [1, 10])
        plot(folder / "p95.svg", "p95 del tiempo de respuesta", "Milisegundos",
             "p95_ms", series, [1, 10], knees, 500)
        plot(folder / "throughput.svg", "Throughput exitoso",
             "Peticiones exitosas por segundo", "throughput",
             series, [1, 10], knees, 100)
        plot(folder / "errores.svg", "Errores del flujo de pedidos",
             "Porcentaje de peticiones", "error_pct",
             series, [1, 10], knees, 1)

        for name in ("resultados.csv", "errores.csv", "resumen.md", "p95.svg",
                     "throughput.svg", "errores.svg"):
            with self.subTest(name):
                self.assertTrue((folder / name).is_file())

        with (folder / "resultados.csv").open(encoding="utf-8", newline="") as stream:
            rows = list(csv.DictReader(stream))
        self.assertEqual(len(rows), 4)
        self.assertEqual([(row["Fase"], row["Usuarios"]) for row in rows],
                         [("Antes", "1"), ("Antes", "10"),
                          ("Después", "1"), ("Después", "10")])
        self.assertEqual(rows[1]["p95 (ms)"], "240.000")

        with (folder / "errores.csv").open(encoding="utf-8", newline="") as stream:
            errors = list(csv.DictReader(stream))
        self.assertEqual(len(errors), 2)
        self.assertEqual({(row["Tipo"], row["Ocurrencias"]) for row in errors},
                         {("HTTP 503", "2"), ("Timeout", "1")})

        for name in ("p95.svg", "throughput.svg", "errores.svg"):
            with self.subTest(name):
                root = ET.parse(folder / name).getroot()
                self.assertTrue(root.tag.endswith("svg"))
                titles = [node.text for node in root.iter()
                          if node.tag.endswith("title")]
                self.assertIn("Antes, 1 usuarios: ", "\n".join(titles))
                self.assertIn("Después, 10 usuarios: ", "\n".join(titles))
                self.assertGreaterEqual(
                    len([node for node in root.iter() if node.tag.endswith("circle")]), 4)


if __name__ == "__main__":
    unittest.main()
