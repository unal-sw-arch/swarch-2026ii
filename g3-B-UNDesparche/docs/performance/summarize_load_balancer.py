#!/usr/bin/env python3
"""Summarize the Events Load Balancer JMeter run and evaluate its acceptance gates."""

from __future__ import annotations

import argparse
import csv
import json
import math
import re
import sys
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

ACCESS_REQUEST_PATTERN = re.compile(
    r'\bevents_backend/(?P<server>events-1|events-2)\s+'
    r'\d+/\d+/\d+/\d+/\d+\s+(?P<status>\d{3})\s+\d+.*?'
    r'"GET /events/\?_lb_request_id=(?P<request_id>[0-9a-f-]{36}) HTTP/1\.1"'
)
REQUEST_ID_PATTERN = re.compile(r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")
START_PATTERN = re.compile(r"Starting standalone test.*\((\d{13})\)")


def percentile(values: list[int], p: float) -> int:
    ordered = sorted(values)
    return ordered[max(0, math.ceil(p * len(ordered)) - 1)]


def request_id_from_url(value: str) -> str | None:
    try:
        values = parse_qs(urlsplit(value).query).get("_lb_request_id", [])
    except ValueError:
        return None
    if len(values) != 1 or not REQUEST_ID_PATTERN.fullmatch(values[0]):
        return None
    return values[0]


def load_start_time(jmeter_log: Path, samples: list[dict[str, str]]) -> int:
    log_text = jmeter_log.read_text(encoding="utf-8-sig", errors="replace")
    match = START_PATTERN.search(log_text)
    if match:
        return int(match.group(1))
    timestamps = [int(row["timestamp"]) for row in samples if row.get("timestamp", "").isdigit()]
    if not timestamps:
        raise ValueError("No JMeter start timestamp or sample timestamps were found")
    return min(timestamps)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--jtl", type=Path, required=True)
    parser.add_argument("--jmeter-log", type=Path, required=True)
    parser.add_argument("--haproxy-log", type=Path, required=True)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--mode", choices=("one", "two"), default="two")
    parser.add_argument("--threads", type=int, default=100)
    parser.add_argument("--ramp-seconds", type=int, default=15)
    parser.add_argument("--settle-seconds", type=int, default=5)
    parser.add_argument("--duration-seconds", type=int, help="Total available test time including ramp and stabilization")
    parser.add_argument("--measurement-seconds", type=int, default=300)
    parser.add_argument("--target-rps", type=float, default=30.0)
    parser.add_argument("--minimum-log-coverage", type=float, default=0.95)
    args = parser.parse_args()
    if min(args.ramp_seconds, args.settle_seconds) < 0 or args.measurement_seconds <= 0:
        parser.error("Invalid measurement window")
    if args.duration_seconds is not None and args.duration_seconds < (
        args.ramp_seconds + args.settle_seconds + args.measurement_seconds
    ):
        parser.error("Test duration is shorter than the requested measurement window")
    if not math.isfinite(args.target_rps) or args.target_rps <= 0:
        parser.error("Target rate must be positive and finite")

    with args.jtl.open("r", encoding="utf-8-sig", newline="") as handle:
        reader = csv.DictReader(handle)
        rows = list(reader)
        fields = {name.lower(): name for name in (reader.fieldnames or [])}

    required = {"timestamp", "elapsed", "success", "responsecode"}
    if not required.issubset(fields):
        raise ValueError(f"JTL is missing columns: {sorted(required - set(fields))}")

    normalized_rows = []
    for row in rows:
        try:
            stamp = int(row[fields["timestamp"]])
            elapsed = int(row[fields["elapsed"]])
        except (TypeError, ValueError):
            continue
        normalized_rows.append(
            {
                "timestamp": stamp,
                "elapsed": elapsed,
                "success": row[fields["success"]].strip().lower() == "true",
                "status": row[fields["responsecode"]].strip(),
                "threads": int(row.get(fields.get("allthreads", ""), "0") or 0),
                "request_id": request_id_from_url(row.get(fields.get("url", ""), "")),
            }
        )
    if not normalized_rows:
        raise ValueError("JTL contains no parseable samples")

    test_start_ms = load_start_time(args.jmeter_log, rows)
    steady_start_ms = test_start_ms + (args.ramp_seconds + args.settle_seconds) * 1000
    steady_end_ms = steady_start_ms + args.measurement_seconds * 1000
    measured = [
        row
        for row in normalized_rows
        if steady_start_ms <= row["timestamp"] < steady_end_ms
    ]
    if not measured:
        raise ValueError("No JMeter samples fall inside the steady-state measurement window")

    latencies = [row["elapsed"] for row in measured]
    unexpected = sum(not row["success"] for row in measured)
    rate = len(measured) / args.measurement_seconds
    active_seconds = len({(row["timestamp"] - steady_start_ms) // 1000 for row in measured})
    tolerance = args.target_rps / 30  # 29–31 at the planned 30 requests/s
    error_percent = 100 * unexpected / len(measured)
    min_threads = min(row["threads"] for row in measured)

    measured_ids = [row["request_id"] for row in measured]
    valid_ids = [request_id for request_id in measured_ids if request_id is not None]
    measured_id_set = set(valid_ids)
    duplicate_jmeter_ids = len(valid_ids) - len(measured_id_set)

    logged_requests: dict[str, list[tuple[str, str]]] = {}
    log_text = args.haproxy_log.read_text(encoding="utf-8-sig", errors="replace")
    for line in log_text.splitlines():
        access = ACCESS_REQUEST_PATTERN.search(line)
        if access and access.group("request_id") in measured_id_set:
            logged_requests.setdefault(access.group("request_id"), []).append(
                (access.group("server"), access.group("status"))
            )

    duplicate_log_ids = sum(1 for entries in logged_requests.values() if len(entries) != 1)
    unique_logged_requests = {
        request_id: entries[0]
        for request_id, entries in logged_requests.items()
        if len(entries) == 1
    }
    measured_by_id = {row["request_id"]: row for row in measured if row["request_id"] is not None}
    status_mismatches = sum(
        measured_by_id[request_id]["status"] != status
        for request_id, (_, status) in unique_logged_requests.items()
    )
    distribution = {"events-1": 0, "events-2": 0}
    for server, _ in unique_logged_requests.values():
        distribution[server] += 1

    routed = sum(distribution.values())
    log_coverage = routed / len(measured)
    server_percent = {
        name: (100 * count / routed if routed else 0.0)
        for name, count in distribution.items()
    }
    p95_ms = percentile(latencies, 0.95)
    backend_coverage = (
        all(distribution.values())
        if args.mode == "two"
        else distribution["events-1"] > 0 and distribution["events-2"] == 0
    )
    criteria = {
        f"{args.threads} virtual users active during measurement": min_threads >= args.threads,
        "every measurement second has samples": active_seconds == args.measurement_seconds,
        "rate within target tolerance": args.target_rps - tolerance <= rate <= args.target_rps + tolerance,
        "p95 at or below 2000 ms": p95_ms <= 2000,
        "unexpected errors below 1 percent": error_percent < 1.0,
        "JMeter samples have unique correlation IDs": len(valid_ids) == len(measured)
        and duplicate_jmeter_ids == 0,
        "HAProxy logs cover the required share of measured samples": log_coverage >= args.minimum_log_coverage,
        "each matched request has exactly one HAProxy access log": duplicate_log_ids == 0,
        "HAProxy and JMeter response codes agree": status_mismatches == 0,
        "expected backends served requests": backend_coverage,
        "server split within 40/60 to 60/40": args.mode == "one"
        or routed > 0
        and 40.0 <= server_percent["events-1"] <= 60.0
        and 40.0 <= server_percent["events-2"] <= 60.0,
    }
    result = {
        "status": "PASS" if all(criteria.values()) else "FAIL",
        "mode": args.mode,
        "test_start_utc": datetime.fromtimestamp(test_start_ms / 1000, timezone.utc).isoformat(),
        "ramp_seconds": args.ramp_seconds,
        "stabilization_seconds": args.settle_seconds,
        "measurement_start_offset_seconds": args.ramp_seconds + args.settle_seconds,
        "virtual_users_minimum": min_threads,
        "measurement_seconds": args.measurement_seconds,
        "active_seconds": active_seconds,
        "target_rps": args.target_rps,
        "rate_tolerance_rps": tolerance,
        "requests": len(measured),
        "requests_per_second": round(rate, 3),
        "p95_response_ms": p95_ms,
        "unexpected_errors": unexpected,
        "unexpected_error_percent": round(error_percent, 4),
        "haproxy_routed_requests": routed,
        "haproxy_log_coverage_percent": round(100 * log_coverage, 4),
        "minimum_haproxy_log_coverage_percent": round(100 * args.minimum_log_coverage, 2),
        "unmatched_measured_requests": len(measured) - routed,
        "duplicate_jmeter_request_ids": duplicate_jmeter_ids,
        "duplicate_haproxy_log_request_ids": duplicate_log_ids,
        "response_code_mismatches": status_mismatches,
        "server_requests": distribution,
        "server_percent": {name: round(value, 3) for name, value in server_percent.items()},
        "criteria": criteria,
        "files": {
            # Keep evidence portable and avoid recording local machine paths.
            "jtl": args.jtl.name,
            "jmeter_log": args.jmeter_log.name,
            "haproxy_log": args.haproxy_log.name,
        },
    }
    rendered = json.dumps(result, ensure_ascii=False, indent=2)
    print(rendered)
    if args.output:
        args.output.write_text(rendered + "\n", encoding="utf-8")
    return 0 if result["status"] == "PASS" else 1


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError) as error:
        print(f"ERROR: {error}", file=sys.stderr)
        sys.exit(2)
