"""Customer simulator: reads the catalog and (optionally) posts reviews, one request at a time.

Usage: python3 k8s/cliente.py <out.csv> <seconds> [--writes <first_user_id>]
Each line: time, operation, HTTP status (0 = no answer), latency in ms, pod that answered, user id of the write.
"""
import csv
import json
import sys
import time
import urllib.error
import urllib.request
from datetime import datetime, timezone

BASE = "http://localhost:30081/api/catalog"
INTERVAL = 0.1
TIMEOUT = 3


def call(method, path, body=None, headers=None):
    data = json.dumps(body).encode() if body is not None else None
    request = urllib.request.Request(BASE + path, data=data, method=method, headers=headers or {})
    if data:
        request.add_header("Content-Type", "application/json")
    start = time.time()
    try:
        with urllib.request.urlopen(request, timeout=TIMEOUT) as response:
            response.read()
            return response.status, (time.time() - start) * 1000, response.headers.get("X-Served-By", "")
    except urllib.error.HTTPError as error:
        return error.code, (time.time() - start) * 1000, error.headers.get("X-Served-By", "")
    except Exception:
        return 0, (time.time() - start) * 1000, ""


def main():
    out, seconds = sys.argv[1], float(sys.argv[2])
    next_user = int(sys.argv[4]) if len(sys.argv) > 4 and sys.argv[3] == "--writes" else None
    end = time.time() + seconds
    with open(out, "w", newline="") as file:
        writer = csv.writer(file)
        writer.writerow(["time", "operation", "status", "latency_ms", "served_by", "user_id"])
        while time.time() < end:
            now = datetime.now(timezone.utc).isoformat(timespec="milliseconds")
            status, latency, pod = call("GET", "/products/1")
            writer.writerow([now, "read", status, f"{latency:.0f}", pod, ""])
            if next_user is not None:
                now = datetime.now(timezone.utc).isoformat(timespec="milliseconds")
                headers = {"X-User-Id": str(next_user), "X-User-Name": "Cliente de prueba"}
                status, latency, pod = call("POST", "/products/1/reviews", {"rating": 5, "comment": f"prueba {next_user}"}, headers)
                writer.writerow([now, "write", status, f"{latency:.0f}", pod, next_user])
                next_user += 1
            file.flush()
            time.sleep(INTERVAL)


if __name__ == "__main__":
    main()
