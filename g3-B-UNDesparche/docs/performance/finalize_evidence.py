#!/usr/bin/env python3
"""Validate raw runs, reconcile end-to-end totals, and select comparable Lab 5 runs."""
from __future__ import annotations

import csv
import json
import shutil
from datetime import datetime, timedelta, timezone
from pathlib import Path

HERE = Path(__file__).resolve().parent
EVIDENCE = HERE / "evidence"
SUMMARY = EVIDENCE / "sweep-summary.csv"
ALL_RUNS = EVIDENCE / "sweep-summary-all-runs.csv"
VALID_RUN_SETS = {"fixture-v3", "fixture-v4", "fixture-v5", "fixture-v6"}
BOGOTA = timezone(timedelta(hours=-5), "COT")


def read_jtl(path: Path) -> tuple[list[dict[str, str]], list[dict[str, str]]]:
    with path.open(encoding="utf-8-sig", newline="") as stream:
        rows = list(csv.DictReader(stream))
    posts = [row for row in rows if row.get("label") == "POST subscribe"]
    gets = [row for row in rows if row.get("label") == "GET events"]
    return posts, gets


def read_json(path: Path) -> dict:
    return json.loads(path.read_text(encoding="utf-8-sig"))


def main() -> None:
    if not SUMMARY.exists():
        raise SystemExit(f"Missing {SUMMARY}")
    if not ALL_RUNS.exists():
        shutil.copy2(SUMMARY, ALL_RUNS)
    with ALL_RUNS.open(encoding="utf-8-sig", newline="") as stream:
        archived_rows = list(csv.DictReader(stream))
    with SUMMARY.open(encoding="utf-8-sig", newline="") as stream:
        current_rows = list(csv.DictReader(stream))
    merged = {row.get("run_id", ""): row for row in archived_rows}
    merged.update({row.get("run_id", ""): row for row in current_rows})
    rows = list(merged.values())
    final_rows: list[dict[str, str]] = []
    excluded: list[dict[str, str]] = []
    manifests: dict[str, dict] = {}

    for row in rows:
        run_id = row.get("run_id", "")
        manifest_path = EVIDENCE / f"{run_id}-manifest.json"
        jtl_path = EVIDENCE / f"{run_id}.jtl"
        log_path = EVIDENCE / f"{run_id}-jmeter.log"
        reason = ""
        if not manifest_path.exists() or not jtl_path.exists() or not log_path.exists():
            reason = "faltan manifiesto, JTL o log de JMeter"
        else:
            manifest = read_json(manifest_path)
            manifests[run_id] = manifest
            run_set = manifest.get("run_set", "")
            profile = manifest.get("profile", row.get("profile", ""))
            if run_set not in VALID_RUN_SETS:
                reason = f"corrida de preparación obsoleta ({run_set or 'sin etiqueta'})"
            elif row.get("jmeter_exit") != "0":
                reason = "JMeter terminó con error"
            elif "... end of run" not in log_path.read_text(encoding="utf-8-sig", errors="replace"):
                reason = "JMeter no completó el plan"
            else:
                posts, gets = read_jtl(jtl_path)
                all_201 = [sample for sample in posts if sample.get("responseCode") == "201"]
                valid_429 = [sample for sample in posts if sample.get("responseCode") == "429" and sample.get("success") == "true"]
                full_post_count = len(posts)
                db_count = int(manifest.get("eventsdb_subscriptions", row.get("eventsdb_subscriptions", "0")) or 0)
                dry_count = int(manifest.get("dry_run_confirmations", row.get("dry_run_confirmations", "0")) or 0)
                reconciled = db_count == len(all_201) == dry_count
                manifest.update({
                    "jmeter_full_post_attempts": full_post_count,
                    "jmeter_full_201": len(all_201),
                    "jmeter_full_valid_429": len(valid_429),
                    "jmeter_full_get_samples": len(gets),
                    "end_to_end_reconciled": reconciled,
                })
                manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
                row.update({
                    "run_set": run_set,
                    "jmeter_full_post_attempts": str(full_post_count),
                    "jmeter_full_201": str(len(all_201)),
                    "jmeter_full_valid_429": str(len(valid_429)),
                    "end_to_end_reconciled": str(reconciled),
                })
                if not reconciled:
                    reason = f"E2E no coincide en corrida completa: JMeter 201={len(all_201)}, EventsDB={db_count}, dry-run={dry_count}"
                elif profile == "target-30-post-s":
                    per_second_path = EVIDENCE / f"{run_id}-per-second.csv"
                    with per_second_path.open(encoding="utf-8-sig", newline="") as per_stream:
                        buckets = list(csv.DictReader(per_stream))
                    mean_rate = sum(int(bucket["attempts"]) for bucket in buckets) / len(buckets) if buckets else 0
                    if len(buckets) != 30 or not 29 <= mean_rate <= 31:
                        reason = f"se desvía del estímulo estable 29-31 POST/s (n={len(buckets)}, media={mean_rate:.2f}/s)"
                    elif int(row.get("unexpected_post", "0") or 0) != 0 or int(row.get("get_failed", "0") or 0) != 0:
                        reason = "fallos inesperados POST o GET en la ventana estable"
                if reason:
                    excluded.append({"run_id": run_id, "profile": profile, "reason": reason})
                else:
                    final_rows.append(row)
        if reason and not any(item["run_id"] == run_id for item in excluded):
            excluded.append({"run_id": run_id, "profile": row.get("profile", ""), "reason": reason})

    # Also flag truncated or preflight JTLs that never made it into a summary row.
    listed = {row.get("run_id", "") for row in rows}
    for jtl_path in EVIDENCE.glob("*-threads-*.jtl"):
        run_id = jtl_path.stem
        if run_id in listed:
            continue
        log_path = EVIDENCE / f"{run_id}-jmeter.log"
        completed = log_path.exists() and "... end of run" in log_path.read_text(encoding="utf-8-sig", errors="replace")
        excluded.append({"run_id": run_id, "profile": "concurrency-sweep", "reason": "JTL sin resumen" if completed else "corrida interrumpida/incompleta; fuera de resultados"})

    fields = list(dict.fromkeys(key for row in final_rows for key in row))
    with SUMMARY.open("w", encoding="utf-8", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=fields)
        writer.writeheader()
        writer.writerows(final_rows)
    archive_fields = list(dict.fromkeys(key for row in rows for key in row))
    with ALL_RUNS.open("w", encoding="utf-8", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=archive_fields)
        writer.writeheader()
        writer.writerows(rows)
    excluded_path = EVIDENCE / "excluded-runs.csv"
    with excluded_path.open("w", encoding="utf-8", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=["run_id", "profile", "reason"])
        writer.writeheader()
        writer.writerows(excluded)

    if not final_rows:
        raise SystemExit("No comparable runs passed validation; retained the all-runs archive and wrote exclusions.")
    print(f"Selected {len(final_rows)} valid runs; excluded {len(excluded)}. Summary: {SUMMARY}")
    print("Dates (America/Bogota):")
    for run_set in sorted({row.get("run_set", "") for row in final_rows}):
        dates = [int(manifests[row["run_id"]]["jmeter_test_start_epoch_ms"]) for row in final_rows if row.get("run_set") == run_set and row["run_id"] in manifests]
        if dates:
            start = datetime.fromtimestamp(min(dates) / 1000, timezone.utc).astimezone(BOGOTA)
            end = datetime.fromtimestamp(max(dates) / 1000, timezone.utc).astimezone(BOGOTA)
            print(f"  {run_set}: {start.isoformat()} .. {end.isoformat()}")


if __name__ == "__main__":
    main()
