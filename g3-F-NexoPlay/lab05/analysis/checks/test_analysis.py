"""Fixtures SINTÉTICAS solo para QA; nunca se guardan como mediciones de NexoPlay."""
import csv
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

BASE = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(BASE))
import analysis
import capture_environment
import reporting
import register_run
import lab_requirements


class AnalysisChecks(unittest.TestCase):
    def setUp(self):
        safe_root = BASE.parents[1] / "artifacts/performance_analysis_checks"
        safe_root.mkdir(parents=True, exist_ok=True)
        self.directory = tempfile.TemporaryDirectory(prefix="synthetic_qa_", dir=safe_root)
        self.root = Path(self.directory.name).resolve()
        self.assertTrue(self.root.is_relative_to(safe_root.resolve()))  # Verified before recursive temporary cleanup.
        self.addCleanup(self.directory.cleanup)
        (self.root / "data/raw").mkdir(parents=True)
        (self.root / "data/metadata").mkdir(parents=True)

    def manifest(self, identifier="synthetic-before", phase="before", users=1, epoch=0):
        start = analysis.pd.to_datetime(epoch + 60000, unit="ms", utc=True)
        return {"run_id": identifier, "phase": phase, "condition": "baseline" if phase == "before" else "lb2",
            "comparison_group": "SYNTHETIC_QA_ONLY", "repetition": 1, "commit": "abcdef0123456789",
            "replicas": 1 if phase == "before" else 2, "users_target": users, "ramp_up_s": 60, "steady_duration_s": 300,
            "steady_start_utc": start.isoformat(), "steady_end_utc": (start + analysis.pd.Timedelta(seconds=300)).isoformat(),
            "capture_start_utc": (start - analysis.pd.Timedelta(seconds=60)).isoformat(),
            "capture_end_utc": (start + analysis.pd.Timedelta(seconds=301)).isoformat(), "log_complete": True,
            "jtl_file": f"data/raw/{identifier}.jtl", "measurement_type": "performance",
            "video": {"id": "SYNTHETIC_VIDEO", "resolution_height": 720, "duration_s": 620, "mean_media_bitrate_mbps": 2.5},
            "segment_interval_s": 4, "threads_column": "grpThreads", "playlist_refresh_segments": 15,
            "limits_per_replica": {"cpu_cores": 2, "memory_bytes": 2147483648},
            "load_balancer": {"enabled": phase == "after"}, "plan_sha256": "synthetic-plan-not-real",
            "streaming_image_id": "synthetic-image-not-real", "cache_condition": "synthetic-warm",
            "generator_machine_id": "synthetic-generator", "application_machine_id": "synthetic-app",
            "generator_configuration": "synthetic-configuration", "dependencies_configuration": "synthetic-dependencies"}

    def write(self, manifest, rows):
        path = self.root / manifest["jtl_file"]
        columns = sorted(set().union(*(row.keys() for row in rows)))
        with path.open("w", newline="", encoding="utf-8") as stream:
            writer = csv.DictWriter(stream, fieldnames=columns)
            writer.writeheader()
            writer.writerows(rows)
        return path

    def row(self, timestamp, label="segment", elapsed=100, success="true", code="200", users=1):
        return {"timeStamp": timestamp, "elapsed": elapsed, "label": label, "responseCode": code,
                "success": success, "bytes": 1024, "Latency": 1, "grpThreads": users, "segment_duration_s": 4}

    def full_run(self, identifier="synthetic-before", phase="before", users=1, epoch=0):
        manifest = self.manifest(identifier, phase, users, epoch)
        interval_ms = int(4000 / users)
        rows = [self.row(timestamp, users=users) for timestamp in range(epoch + 60000, epoch + 360000, interval_ms)]
        for label in ("playlist_master", "playlist_720p"):
            rows += [self.row(epoch + 60000 + n * 7000, label, users=users) for n in range(40)]
        self.write(manifest, rows)
        return analysis.load_run(self.root, manifest)

    def test_start_cohort_boundary_and_failures_keep_full_elapsed(self):
        manifest = self.manifest()
        manifest.update(steady_duration_s=10, steady_end_utc="1970-01-01T00:01:10Z")
        rows = [self.row(59900, elapsed=200), self.row(60000, elapsed=100),
                self.row(69900, elapsed=1000, success="false", code="Non HTTP response code: SocketTimeoutException"), self.row(70000)]
        source = self.write(manifest, rows)
        before = analysis.digest(source)
        run = analysis.load_run(self.root, manifest)
        self.assertTrue(run.valid, run.issues)
        metrics, _, _ = analysis.metric_tables([run])
        segment = metrics.loc[metrics.request_type.eq("segment")].iloc[0]
        self.assertEqual(segment.requests, 2)
        self.assertEqual(segment.mean_elapsed_ms, 550)
        self.assertEqual(segment.p95_elapsed_ms, 1000)  # Latency=1 must NOT hide full download.
        self.assertEqual(segment.total_rps, .2)
        self.assertEqual(segment.successful_rps, .1)
        self.assertEqual(segment.unexpected_error_pct, 50)
        self.assertEqual(run.evidence["crosses_left"], 1)
        self.assertEqual(run.evidence["crosses_right"], 1)
        self.assertEqual(analysis.digest(source), before)

    def test_invalid_numeric_or_boolean_data_are_not_silently_dropped(self):
        for field, value in (("elapsed", -1), ("bytes", "invalid"), ("timeStamp", "yesterday"), ("success", "maybe")):
            with self.subTest(field=field):
                row = self.row(60000)
                row[field] = value
                manifest = self.manifest()
                self.write(manifest, [row])
                run = analysis.load_run(self.root, manifest)
                self.assertFalse(run.valid)
                self.assertTrue(analysis.metric_tables([run])[0].empty)

    def test_missing_files_and_empty_registry_produce_no_figures(self):
        runs, issues = analysis.load_runs(self.root)
        self.assertEqual(runs, [])
        self.assertTrue(issues)
        run = analysis.load_run(self.root, self.manifest())
        self.assertFalse(run.valid)
        metrics, _, samples = analysis.metric_tables([])
        self.assertTrue(metrics.empty)
        self.assertEqual(reporting.curve_figures(metrics, analysis.repetition_table(samples, metrics), self.root / "figures", False), [])
        self.assertFalse((self.root / "figures").exists())

    def test_slo_200_requires_sustained_load_and_not_functional_smoke(self):
        run = self.full_run(users=200)
        self.assertTrue(run.valid, run.issues)
        self.assertTrue(analysis.qualify_load(run)["sustained_load"])
        self.assertEqual(analysis.goals_200([run]).iloc[0]["status"], "cumple")
        run.manifest["measurement_type"] = "functional"
        self.assertEqual(analysis.goals_200([run]).iloc[0]["status"], "no evaluable")
        metrics, _, samples = analysis.metric_tables([run])
        self.assertTrue(analysis.repetition_table(samples, metrics).empty)
        run.manifest["measurement_type"] = "performance"
        run.steady["grpThreads"] = 100
        self.assertEqual(analysis.goals_200([run]).iloc[0]["status"], "no evaluable")

    def test_missing_metadata_and_different_cache_prevent_comparable_claim(self):
        before = self.full_run()
        after = self.full_run("synthetic-after", "after", epoch=1000000)
        pair = analysis.compare_pairs([before, after]).iloc[0]
        self.assertEqual(pair["status"], "comparable")
        after.manifest["cache_condition"] = "synthetic-cold"
        pair = analysis.compare_pairs([before, after]).iloc[0]
        self.assertEqual(pair["status"], "revisar")
        self.assertIn("cache_condition", pair["differences"])
        self.assertEqual(analysis.compare_pairs([before]).iloc[0]["status"], "sin par")

    def test_repeated_percentiles_are_not_averaged_as_pooled_p95(self):
        before = self.full_run()
        another = self.full_run("synthetic-second", epoch=1000000)
        another.manifest["repetition"] = 2
        before.steady["elapsed"] = 1
        another.steady["elapsed"] = 1000
        metrics, _, samples = analysis.metric_tables([before, another])
        table = analysis.repetition_table(samples, metrics)
        segment = table.loc[table.request_type.eq("segment")].iloc[0]
        self.assertEqual(segment.p95_run_median_ms, 500.5)
        self.assertEqual(segment.pooled_requests_p95_ms, 1000)

    def test_cpu_and_memory_units_and_no_forced_elbow(self):
        self.assertEqual(reporting.parse_size("2GiB"), 2 * 1024**3)
        self.assertEqual(reporting.parse_size("2GB"), 2 * 1000**3)
        self.assertIsNone(reporting.parse_size("no disponible"))
        repetitions = analysis.pd.DataFrame([
            {"phase": "before", "condition": "baseline", "comparison_group": "SYNTHETIC_QA_ONLY", "request_type": "segment",
             "users_target": users, "pooled_requests_p95_ms": latency, "rps_median": throughput, "error_pct_median": 0}
            for users, latency, throughput in ((50,100,12.5),(200,110,50))])
        self.assertFalse(analysis.elbow_signals(repetitions).iloc[0].observed_signal)

    def test_capture_can_run_without_docker_and_rejects_secret_keys(self):
        with patch.object(capture_environment, "command", return_value=None):
            captured = capture_environment.capture(self.root)
        self.assertEqual(captured["docker"]["status"], "no disponible")
        self.assertEqual(captured["versions_detected"]["jmeter"], "no disponible")
        self.assertIsNone(captured["roles"]["load_generator_shares_application_machine"])
        bad = self.root / "manual.json"
        bad.write_text('{"password":"SYNTHETIC_QA_ONLY"}', encoding="utf-8")
        with self.assertRaises(ValueError):
            capture_environment.safe_manual(bad)

    def test_real_plotting_pipeline_uses_only_isolated_synthetic_qa_directory(self):
        run = self.full_run(users=200)
        metrics, _, samples = analysis.metric_tables([run])
        repeats = analysis.repetition_table(samples, metrics)
        figures = self.root / "SYNTHETIC_QA_FIGURES"
        save = reporting.save_figure
        def verify_limits(fig, directory, name):
            for axis in fig.axes:
                lower, upper = axis.get_ylim()
                for line in axis.lines:
                    values = [float(value) for value in line.get_ydata() if not analysis.pd.isna(value)]
                    if values:
                        self.assertLessEqual(max(values), upper, f"Hidden data/reference in {name}")
                        self.assertGreaterEqual(min(values), lower, f"Hidden data/reference in {name}")
            return save(fig, directory, name)
        with patch.object(reporting, "save_figure", side_effect=verify_limits):
            files = reporting.curve_figures(metrics, repeats, figures, show=False)
            files += reporting.temporal_figures(analysis.temporal_table([run]), analysis.pd.DataFrame(), figures, show=False)
        self.assertEqual(len(files), 10)
        self.assertTrue(all(Path(file).is_file() for file in files))
        self.assertTrue(all(Path(file).is_relative_to(self.root) for file in files))

    def test_incomplete_window_and_checksum_change_are_explicit(self):
        run = self.full_run(users=200)
        run.steady = run.steady.loc[run.steady["_start"].lt(run.evidence["start"] + analysis.pd.Timedelta(seconds=30))]
        self.assertFalse(analysis.qualify_load(run)["sustained_load"])
        self.assertEqual(analysis.goals_200([run]).iloc[0]["status"], "no evaluable")
        run.manifest["source_jtl_sha256"] = "not-a-real-checksum"
        self.assertFalse(analysis.load_run(self.root, run.manifest).valid)

    def test_registration_reuses_helper_without_modifying_jtl_or_inventing_capture_end(self):
        source = self.root / "original-helper"
        source.mkdir()
        legacy = {"architecture": "baseline", "baseline_commit": "abcdef0123456789", "users": 200,
                  "ramp_seconds": 60, "steady_seconds": 300, "video_id": "SYNTHETIC_VIDEO",
                  "functional_only": False, "cache_condition": "synthetic", "plan_files": []}
        (source / "run.json").write_text(json.dumps(legacy), encoding="utf-8")
        row = self.row(60000)
        row.update(test_start_ms=0, run_id="synthetic-import")
        with (source / "results.jtl").open("w", newline="", encoding="utf-8") as stream:
            writer = csv.DictWriter(stream, fieldnames=list(row))
            writer.writeheader(); writer.writerow(row)
        checksum = analysis.digest(source / "results.jtl")
        manifest = register_run.register(self.root, source)
        self.assertEqual(analysis.digest(self.root / manifest["jtl_file"]), checksum)
        self.assertEqual(analysis.digest(source / "results.jtl"), checksum)
        self.assertIsNone(manifest["capture_end_utc"])
        self.assertIsNone(manifest["video"]["mean_media_bitrate_mbps"])
        self.assertEqual(manifest["steady_start_utc"], "1970-01-01T00:01:00+00:00")
        with self.assertRaises(ValueError):
            register_run.register(self.root, source)

    def test_pdf_matrix_keeps_eight_pending_rows_without_measurements(self):
        protocol = lab_requirements.load_protocol()
        table, coverage = lab_requirements.pdf_tables([], analysis.pd.DataFrame(), protocol)
        self.assertEqual(len(table), 8)
        self.assertTrue(table["status"].eq("pendiente").all())
        self.assertTrue(table[["avg_latency_ms", "p95_latency_ms", "throughput_rps", "error_rate_pct"]].isna().all().all())
        self.assertEqual(coverage["users_target"].tolist(), [1, 50, 200, 500] * 2)
        self.assertTrue(coverage["measured_repetitions"].eq(0).all())
        protocol["omitted_loads"] = [{"phase": "after", "condition": "lb2", "users_target": 500, "justification": "SYNTHETIC_QA: limited injector"}]
        table, _ = lab_requirements.pdf_tables([], analysis.pd.DataFrame(), protocol)
        self.assertEqual(table.iloc[-1]["status"], "omitido con justificación")
        self.assertIsNone(table.iloc[-1]["throughput_rps"])

    def test_pdf_table_matches_elapsed_and_excludes_functional_results(self):
        run = self.full_run(users=200)
        metrics, _, _ = analysis.metric_tables([run])
        table, coverage = lab_requirements.pdf_tables([run], metrics, lab_requirements.load_protocol())
        measured = table.loc[table["status"].eq("medido")].iloc[0]
        self.assertEqual(measured["avg_latency_ms"], 100)
        self.assertEqual(measured["p95_latency_ms"], 100)
        self.assertTrue(measured["sustained_load"])
        self.assertEqual(coverage["measured_repetitions"].sum(), 1)
        run.manifest["measurement_type"] = "functional"
        metrics, _, _ = analysis.metric_tables([run])
        table, coverage = lab_requirements.pdf_tables([run], metrics, lab_requirements.load_protocol())
        self.assertTrue(table["avg_latency_ms"].isna().all())
        self.assertEqual(coverage["measured_repetitions"].sum(), 0)

    def test_project_slo_is_configurable_and_six_parts_are_required(self):
        run = self.full_run(users=200)
        protocol = lab_requirements.load_protocol()
        protocol["slo_200"]["segment_p95_ms"] = 50
        self.assertEqual(analysis.goals_200([run], protocol).iloc[0]["status"], "no cumple")
        self.assertEqual(analysis.goals_200([run]).iloc[0]["status"], "cumple")
        del protocol["quality_scenario"]["source"]
        (self.root / "protocol.json").write_text(json.dumps(protocol), encoding="utf-8")
        with self.assertRaises(ValueError):
            lab_requirements.load_protocol(self.root)

    def test_after_reads_before_in_place_and_rejects_mixed_local_phases(self):
        before = self.full_run(users=1)
        registry = self.root / "data/metadata/runs.json"
        registry.write_text(json.dumps({"runs": [before.manifest]}), encoding="utf-8")
        (self.root / "analysis_context.json").write_text('{"phase":"before","branch":"main"}', encoding="utf-8")
        after = self.root / "after"
        (after / "data/metadata").mkdir(parents=True)
        (after / "analysis_context.json").write_text(json.dumps({"phase": "after", "branch": "feature/lab05-streaming-load-balancer", "before_analysis_directory": str(self.root)}), encoding="utf-8")
        checksum = analysis.digest(self.root / before.manifest["jtl_file"])
        runs, _, context = lab_requirements.load_branch_runs(after)
        self.assertEqual(context["phase"], "after")
        self.assertEqual(len(runs), 1)
        self.assertEqual(runs[0].evidence["analysis_base"], str(self.root))
        self.assertEqual(analysis.digest(self.root / before.manifest["jtl_file"]), checksum)
        self.assertFalse((after / "data/raw").exists())
        registry_after = after / "data/metadata/runs.json"
        registry_after.write_text(json.dumps({"runs": [before.manifest]}), encoding="utf-8")
        with self.assertRaises(ValueError):
            lab_requirements.load_branch_runs(after)

    def test_before_inventory_and_p95_work_without_load_balancer_files(self):
        (self.root / "compose.yaml").write_text("services:\n  streaming-service:\n    image: streaming\n  redis:\n    image: redis\n", encoding="utf-8")
        inventory = analysis.architecture_inventory(self.root)
        self.assertFalse(inventory["load_balancer_enabled"])
        self.assertEqual(inventory["cpu_per_replica_default"], "sin límite explícito")
        with patch.object(analysis, "existing", None):
            self.assertEqual(analysis.p95(list(range(1, 101))), 95)
            self.assertIsNone(analysis.p95([]))


if __name__ == "__main__":
    unittest.main()
