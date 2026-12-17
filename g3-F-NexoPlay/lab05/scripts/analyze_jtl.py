"""Evaluate full-download elapsed times in the steady window, never TTFB alone."""
import argparse
import csv
import json
import math
from pathlib import Path


def p95(values):
    return sorted(values)[math.ceil(len(values) * .95) - 1] if values else None


def analyze(rows, users=200, ramp_seconds=60, steady_seconds=300):
    preflight_ok = any(row["label"] == "preflight" and row["success"] == "true" for row in rows)
    samples = [row for row in rows if row.get("phase") == "steady" and row["label"] in {"segment", "playlist_master", "playlist_720p", "catalog"}]
    segment = [row for row in samples if row["label"] == "segment"]
    playlist = [row for row in samples if row["label"].startswith("playlist_")]
    failed = [row for row in samples if row["success"] != "true" or row["responseCode"] != "200"]
    elapsed = lambda group: [float(row["elapsed"]) for row in group]
    starts = {int(row["test_start_ms"]) for row in samples if row.get("test_start_ms")}
    start = min(starts) if starts else None
    steady_begin = start + ramp_seconds * 1000 if start is not None else None
    steady_end = steady_begin + steady_seconds * 1000 if start is not None else None
    covered = (min(steady_end, max(int(row["timeStamp"]) + float(row["elapsed"]) for row in segment)) -
        max(steady_begin, min(int(row["timeStamp"]) for row in segment))) / 1000 if segment else 0
    durations = [float(row["segment_duration_s"]) for row in segment if row.get("segment_duration_s")]
    mean_duration = sum(durations) / len(durations) if durations else None
    expected_rps = users / mean_duration if mean_duration else None
    rps = len(segment) / steady_seconds
    interior = [row for row in segment if steady_begin + 5000 <= int(row["timeStamp"]) < steady_end - 5000] if segment else []
    concurrent = min((int(row.get("grpThreads", "0")) for row in interior), default=0)
    error_rate = len(failed) / len(samples) if samples else None
    playlist_p95, segment_p95 = p95(elapsed(playlist)), p95(elapsed(segment))
    by_playlist = {label: p95(elapsed([row for row in playlist if row["label"] == label]))
                   for label in ("playlist_master", "playlist_720p")}
    checks = {
        "preflight_succeeded": preflight_ok,
        "performance_video_not_functional_override": bool(samples) and all(row.get("measurement") == "performance" for row in samples),
        "one_test_epoch": len(starts) == 1,
        "steady_coverage_at_least_95_percent": covered >= steady_seconds * .95,
        "requested_concurrency_observed": concurrent >= users,
        "achieved_segment_rate_at_least_90_percent_of_schedule": expected_rps is not None and rps >= expected_rps * .90,
        "playlist_p95_ms_at_most_500": all(value is not None and value <= 500 for value in by_playlist.values()),
        "segment_p95_ms_at_most_1000": segment_p95 is not None and segment_p95 <= 1000,
        "unexpected_errors_below_1_percent": error_rate is not None and error_rate < .01,
    }
    return {"accepted": all(checks.values()), "users": users, "ramp_seconds": ramp_seconds,
        "steady_seconds": steady_seconds, "checks": checks, "steady_samples": len(samples),
        "playlist_samples": len(playlist), "segment_samples": len(segment), "unexpected_errors": len(failed),
        "unexpected_error_rate": error_rate, "playlist_p95_elapsed_ms": playlist_p95,
        "playlist_p95_elapsed_ms_by_label": by_playlist,
        "segment_p95_elapsed_ms": segment_p95, "segment_requests_per_s": rps,
        "all_http_requests_per_s": len(samples) / steady_seconds,
        "expected_segment_requests_per_s_from_observed_extinf": expected_rps,
        "covered_steady_seconds": covered, "minimum_interior_concurrency": concurrent,
        "segment_body_mib_per_s": sum(int(row.get("body_bytes") or 0) for row in segment) / steady_seconds / 2**20,
        "backends": sorted({row.get("backend", "unknown") for row in samples}),
        "note": "elapsed includes complete response download. Load/coverage checks qualify the experiment; SLO checks are separate. No synthetic performance results are generated."}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("jtl", type=Path)
    parser.add_argument("--users", type=int, default=200)
    parser.add_argument("--ramp-seconds", type=int, default=60)
    parser.add_argument("--steady-seconds", type=int, default=300)
    args = parser.parse_args()
    if args.users < 1 or args.ramp_seconds < 0 or args.steady_seconds < 1:
        parser.error("Invalid load/window parameters")
    with args.jtl.open(encoding="utf-8-sig", newline="") as stream:
        result = analyze(list(csv.DictReader(stream)), args.users, args.ramp_seconds, args.steady_seconds)
    print(json.dumps(result, indent=2))
    return 0 if result["accepted"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
