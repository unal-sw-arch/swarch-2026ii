"""Summarizes one Part B failover test (evidence/failover-<timestamp>/).

usage: summarize_failover.py <evidence dir>
Reads fault.txt, controller.jsonl, writer.jsonl, probe.jsonl and
rows-new-primary.txt and prints the failover timeline (relative to the fault),
the impact on the user flow (catalog probe) and on writes, and the state check:
every write acknowledged to the client must exist exactly once on the new
primary.
"""
import json
import sys
from datetime import datetime, timedelta
from pathlib import Path

d = Path(sys.argv[1])


def parse(ts):
    return datetime.fromisoformat(ts.strip().replace("Z", "+00:00"))


def jsonl(name):
    rows = []
    for line in (d / name).read_text().splitlines():
        if line.startswith("{"):
            rows.append(json.loads(line))
    return rows


fault = parse((d / "fault.txt").read_text())


def rel(ts):
    return f"{(parse(ts) - fault).total_seconds():+.3f} s"


print(f"fault injected (docker pause of the primary's node): {fault.isoformat()}")

# --- Controller timeline -----------------------------------------------------
print("\n== failover controller timeline")
ctl = jsonl("controller.jsonl")
steps = ["primary_check_failed", "failure_detected", "old_primary_unrouted", "old_primary_fenced",
         "standby_promoted", "route_set", "failover_completed"]
last_ok = [c for c in ctl if c["event"] == "heartbeat" and parse(c["ts"]) < fault]
if last_ok:
    hb = last_ok[-1]
    print(f"  last heartbeat before fault      {rel(hb['ts'])}  primary lsn {hb['primary']['lsn']}"
          f"  standby replay lsn {hb['standby'] and hb['standby'].get('replay_lsn')}  replicas {hb['primary']['replicas']}")
for c in ctl:
    if parse(c["ts"]) >= fault and c["event"] in steps:
        extra = {k: v for k, v in c.items() if k not in ("ts", "event")}
        print(f"  {c['event']:<32} {rel(c['ts'])}  {json.dumps(extra)}")
completed = [c for c in ctl if c["event"] == "failover_completed" and parse(c["ts"]) >= fault]

# --- User flow: catalog through Streaming -------------------------------------
print("\n== user flow: GET /videos through Streaming (probe every 100 ms)")
probe = sorted(jsonl("probe.jsonl"), key=lambda r: r["ts"])
ok = lambda r: r["status"] == 200  # noqa: E731
after = [r for r in probe if parse(r["ts"]) >= fault]
before = [r for r in probe if parse(r["ts"]) < fault]
print(f"  requests: {len(probe)} total, {len(before)} before fault ({sum(not ok(r) for r in before)} failed), "
      f"{len(after)} after fault ({sum(not ok(r) for r in after)} failed)")
def done(r):  # when the answer (or the client timeout) arrived
    return parse(r["ts"]) + timedelta(milliseconds=r["ms"])


def rel_t(t):
    return f"{(t - fault).total_seconds():+.3f} s"


first_fail = next((r for r in after if not ok(r)), None)
if first_fail:
    fails = [r for r in after if not ok(r)]
    last_fail = max(fails, key=done)
    # Restored: the first success that arrived after the last failure arrived
    # and was not followed by any other failure.
    recovered = min((r for r in after if ok(r) and done(r) > done(last_fail)), key=done, default=None)
    print(f"  first failed request             sent {rel(first_fail['ts'])}  "
          f"({first_fail.get('error') or first_fail['status']} after {first_fail['ms']} ms)")
    print(f"  last failure answered            {rel_t(done(last_fail))}  (sent {rel(last_fail['ts'])})")
    first_ok_after = min((r for r in after if ok(r)), key=done, default=None)
    if first_ok_after:
        print(f"  first success answered           {rel_t(done(first_ok_after))}  (sent {rel(first_ok_after['ts'])}, "
              f"{first_ok_after['ms']} ms, newest entry {first_ok_after.get('newest')})")
    if recovered:
        print(f"  stable restoration               {rel_t(done(recovered))}  (sent {rel(recovered['ts'])}, "
              f"newest entry {recovered.get('newest')})")
        print(f"  requests sent before restoration and failed: "
              f"{sum(1 for r in fails if done(r) <= done(recovered))}")
    errors = {}
    for r in after:
        if not ok(r):
            key = r.get("error") or str(r["status"])
            errors[key] = errors.get(key, 0) + 1
    print(f"  failures by cause: {errors}")
else:
    print("  no failed request after the fault")
if after:
    print(f"  availability after fault: {100 * sum(ok(r) for r in after) / len(after):.2f} %")

# --- Writes -------------------------------------------------------------------
print("\n== writes: INSERT into video_metadata every 200 ms")
writes = jsonl("writer.jsonl")
max_logged = max(w["seq"] for w in writes)
acked = {w["seq"] for w in writes if w["ok"]}
failed = [w for w in writes if not w["ok"]]
last_ack_before = max((w for w in writes if w["ok"] and parse(w["ts"]) < fault), key=lambda w: w["seq"], default=None)
first_ack_after = next((w for w in writes if w["ok"] and parse(w["ts"]) >= fault), None)
print(f"  attempts {len(writes)}, acknowledged {len(acked)}, failed {len(failed)}")
if last_ack_before:
    print(f"  last ack before fault            seq {last_ack_before['seq']}  {rel(last_ack_before['ts'])}  server {last_ack_before['server']}")
if first_ack_after:
    print(f"  first ack after fault            seq {first_ack_after['seq']}  {rel(first_ack_after['ts'])}  server {first_ack_after['server']}")
servers = sorted({w["server"] for w in writes if w["ok"]})
print(f"  servers that acknowledged writes: {servers}")

# --- State correctness on the new primary --------------------------------------
print("\n== state on the new primary")
present = {}
for line in (d / "rows-new-primary.txt").read_text().splitlines():
    if " | " in line:
        title, count = line.rsplit(" | ", 1)
        seq = int(title.rsplit("-", 1)[1])
        if seq <= max_logged:  # rows inserted after the writer log was captured are not judged
            present[seq] = int(count)
lost = sorted(acked - present.keys())
duplicates = sorted(s for s, n in present.items() if n > 1)
unacked_present = sorted(present.keys() - acked)
failed_seqs = {w["seq"] for w in failed}
print(f"  rows of this run on new primary: {len(present)}")
print(f"  acknowledged writes missing (lost): {len(lost)} {lost[:20]}")
print(f"  duplicated rows: {len(duplicates)} {duplicates[:20]}")
print(f"  rows present whose write was not acknowledged (client saw an error, commit had happened): "
      f"{len(unacked_present)} {unacked_present[:20]}")
print(f"  failed writes absent on new primary: {len(failed_seqs - present.keys())}")
if first_ack_after and last_ack_before:
    newest_after = next((r.get("newest") for r in after if ok(r) and r.get("newest")), None)
    print(f"  freshness: last write acked before fault = seq {last_ack_before['seq']}; "
          f"first catalog answer after failover shows {newest_after}")

if completed:
    c = completed[0]
    print(f"\nRESULT: failover completed at {rel(c['ts'])} after the fault "
          f"(detection {c['detection_ms']} ms after the first failed check, takeover {c['takeover_ms']} ms); "
          f"lost acknowledged writes: {len(lost)}; duplicates: {len(duplicates)}")
