# Catalog DB Failover Monitor: watches the active Catalog DB and promotes the warm standby when it fails.
import json
import os
import ssl
import time
import urllib.request
from datetime import datetime, timezone

import psycopg

SA = "/var/run/secrets/kubernetes.io/serviceaccount"
API = "https://kubernetes.default.svc"
NAMESPACE = open(f"{SA}/namespace").read().strip()
CONTEXT = ssl.create_default_context(cafile=f"{SA}/ca.crt")

DB_USER = os.getenv("DB_USER", "kanasta")
DB_PASSWORD = os.getenv("DB_PASSWORD", "")
DB_NAME = os.getenv("DB_NAME", "catalog")
INTERVAL = float(os.getenv("CHECK_INTERVAL", "1"))
MAX_FAILURES = int(os.getenv("MAX_FAILURES", "3"))
REPORT_EVERY = float(os.getenv("REPORT_EVERY", "5"))


def log(event, **data):
    now = datetime.now(timezone.utc).isoformat(timespec="milliseconds")
    print(json.dumps({"time": now, "event": event, **data}), flush=True)


def api(method, path, body=None, content_type="application/merge-patch+json"):
    token = open(f"{SA}/token").read().strip()
    request = urllib.request.Request(API + path, method=method)
    request.add_header("Authorization", f"Bearer {token}")
    data = None
    if body is not None:
        data = json.dumps(body).encode()
        request.add_header("Content-Type", content_type)
    with urllib.request.urlopen(request, data=data, context=CONTEXT, timeout=5) as response:
        return json.loads(response.read())


def db_pods():
    items = api("GET", f"/api/v1/namespaces/{NAMESPACE}/pods?labelSelector=app%3Dcatalog-db")["items"]
    pods = {}
    for item in items:
        if item["metadata"].get("deletionTimestamp"):
            continue
        pods[item["metadata"]["name"]] = {
            "name": item["metadata"]["name"],
            "ip": item["status"].get("podIP"),
            "active": item["metadata"].get("labels", {}).get("active") == "true",
        }
    return pods


def query(ip, sql):
    with psycopg.connect(host=ip, user=DB_USER, password=DB_PASSWORD, dbname=DB_NAME,
                         connect_timeout=1, application_name="catalog-db-monitor",
                         options="-c statement_timeout=1000") as conn:
        return conn.execute(sql).fetchall()


def in_recovery(ip):
    try:
        return query(ip, "SELECT pg_is_in_recovery()")[0][0]
    except Exception:
        return None


def set_active(name, value):
    api("PATCH", f"/api/v1/namespaces/{NAMESPACE}/pods/{name}",
        {"metadata": {"labels": {"active": "true" if value else None}}})


def fence(statefulset):
    api("PATCH", f"/apis/apps/v1/namespaces/{NAMESPACE}/statefulsets/{statefulset}/scale",
        {"spec": {"replicas": 0}})


def report(primary):
    rows = query(primary["ip"], """SELECT application_name, state,
        pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn)::bigint AS lag_bytes,
        pg_current_wal_lsn()::text FROM pg_stat_replication""")
    standbys = [{"name": r[0], "state": r[1], "lag_bytes": r[2]} for r in rows]
    log("replication", primary=primary["name"], wal_lsn=rows[0][3] if rows else None, standbys=standbys)


def fail_over(old_name, pods):
    candidates = [p for name, p in pods.items() if name != old_name and p["ip"] and in_recovery(p["ip"])]
    if not candidates:
        log("no_standby_available")
        return None
    standby = candidates[0]
    old = pods.get(old_name)
    if old:
        set_active(old_name, False)
    fence(old_name.rsplit("-", 1)[0])
    log("old_primary_fenced", pod=old_name)
    query(standby["ip"], "SELECT pg_promote(true, 30)")
    log("standby_promoted", pod=standby["name"])
    set_active(standby["name"], True)
    log("route_switched", service="catalog-db", pod=standby["name"])
    return standby["name"]


def main():
    primary_name = None
    failures = 0
    last_report = 0
    log("monitor_started", interval_s=INTERVAL, max_failures=MAX_FAILURES)
    while True:
        try:
            pods = db_pods()
            if primary_name is None:
                labeled = [p for p in pods.values() if p["active"]]
                found = labeled or [p for p in pods.values() if p["ip"] and in_recovery(p["ip"]) is False]
                if found:
                    primary_name = found[0]["name"]
                    set_active(primary_name, True)
                    log("primary_elected", pod=primary_name)
            else:
                primary = pods.get(primary_name)
                healthy = primary is not None and primary["ip"] and in_recovery(primary["ip"]) is False
                if healthy:
                    if failures:
                        log("primary_recovered", pod=primary_name)
                    failures = 0
                    if not primary["active"]:
                        set_active(primary_name, True)
                    if time.time() - last_report >= REPORT_EVERY:
                        report(primary)
                        last_report = time.time()
                else:
                    failures += 1
                    log("primary_check_failed", pod=primary_name, failures=failures)
                    if failures >= MAX_FAILURES:
                        log("failure_detected", pod=primary_name)
                        new_primary = fail_over(primary_name, pods)
                        if new_primary:
                            primary_name = new_primary
                            failures = 0
        except Exception as error:
            log("monitor_error", error=str(error)[:200])
        time.sleep(INTERVAL)


if __name__ == "__main__":
    main()
