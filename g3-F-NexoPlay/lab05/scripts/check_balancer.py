"""Bounded, sequential functional checks; never a load or performance test."""
import argparse
from collections import Counter
import json
import time
from urllib.request import HTTPRedirectHandler, build_opener, Request
from urllib.error import HTTPError

from inspect_video import inspect, request, resolve


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base-url", default="http://127.0.0.1:18082")
    parser.add_argument("--video-id", required=True)
    parser.add_argument("--expected-backends", type=int, choices=(1, 2), default=2)
    args = parser.parse_args()
    base = args.base_url.rstrip("/")
    status, headers, body, _ = request(base + "/videos?limit=1")
    assert status == 200 and len(json.loads(body)["items"]) <= 1, "Catalog/query failed"
    assert headers.get("Access-Control-Allow-Origin"), "CORS header lost"
    status, headers, body, _ = request(base + "/videos", "OPTIONS")
    assert status == 204 and not body and headers.get("Access-Control-Allow-Methods"), "Preflight changed"
    try:
        build_opener(NoRedirect).open(base + f"/videos/{args.video_id}/master.m3u8", timeout=10)
        raise AssertionError("Expected compatibility redirect")
    except HTTPError as response:
        assert response.code == 301
        location = resolve(base + "/", response.headers["Location"])
        assert location == base + f"/videos/{args.video_id}/hls/master.m3u8"
    media = inspect(base, args.video_id, sample_count=2)
    backends = Counter()
    for _ in range(12):
        status, headers, body, _ = request(base + "/health")
        assert status == 200 and json.loads(body)["status"] == "ok"
        backend = headers.get("X-NexoPlay-Streaming-Backend")
        assert backend and backend != "<NOSRV>", "No selected backend identity"
        backends[backend] += 1
        time.sleep(0.05)
    assert len(backends) == args.expected_backends, dict(backends)
    if args.expected_backends == 2:
        assert max(backends.values()) - min(backends.values()) <= 2, "Unexpected sequential round-robin distribution"
    print(json.dumps({"kind": "functional_only", "catalog_query": "ok", "cors_options": "ok",
        "relative_redirect": "ok", "valid_master_720p_ts": "ok", "backends": dict(backends),
        "video": media, "in_flight_failover_tested": False}, indent=2))


if __name__ == "__main__":
    main()
