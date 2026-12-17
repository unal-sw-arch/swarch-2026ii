"""Summarizes the probe log (one JSON line per request) of a Part A test.

usage: summarize_probe.py <probe.jsonl> [fault_iso_time]
Prints totals, failures, routing per replica and, when the fault time is
given, the requests before/after it and the longest run of failures.
"""
import collections
import json
import sys
from datetime import datetime


def parse(ts):
    return datetime.fromisoformat(ts.replace("Z", "+00:00"))


rows = [json.loads(line) for line in open(sys.argv[1]) if line.startswith("{")]
fault = parse(sys.argv[2]) if len(sys.argv) > 2 else None
ok = [r for r in rows if r["status"] == 200]
failed = [r for r in rows if r["status"] != 200]

print(f"requests: {len(rows)}  ok (200): {len(ok)}  failed: {len(failed)}  "
      f"availability: {100 * len(ok) / max(1, len(rows)):.2f} %")
if rows:
    print(f"window: {rows[0]['ts']} -> {rows[-1]['ts']}")
lat = sorted(r["ms"] for r in ok)
if lat:
    print(f"latency ms (200): p50 {lat[len(lat) // 2]}  p95 {lat[int(len(lat) * 0.95) - 1]}  max {lat[-1]}")
print("served by:")
for pod, n in sorted(collections.Counter(r.get("servedBy") for r in ok).items()):
    print(f"  {pod}: {n}")
for r in failed:
    print(f"  FAILED {r['ts']} status={r['status']} error={r.get('error')} ms={r['ms']}")

if fault:
    after = [r for r in rows if parse(r["ts"]) >= fault]
    print(f"after fault ({fault.isoformat()}): {len(after)} requests, "
          f"{sum(r['status'] != 200 for r in after)} failed")
    run = longest = 0
    for r in after:
        run = run + 1 if r["status"] != 200 else 0
        longest = max(longest, run)
    print(f"longest run of consecutive failures after fault: {longest}")
