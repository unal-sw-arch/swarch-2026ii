import sys
import time
import unittest
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from unittest.mock import AsyncMock, MagicMock, patch

from fastapi import FastAPI
from fastapi.testclient import TestClient

GATEWAY_ROOT = Path(__file__).resolve().parents[1]
if str(GATEWAY_ROOT) not in sys.path:
    sys.path.insert(0, str(GATEWAY_ROOT))

from app import clients, main  # noqa: E402
from app.subscription_throttle import SubscriptionThrottleMiddleware  # noqa: E402


class SubscriptionThrottleTests(unittest.TestCase):
    def test_concurrent_requests_cannot_exceed_limit(self):
        app = FastAPI()
        app.add_middleware(SubscriptionThrottleMiddleware, max_requests=15)

        @app.post("/events/{event_id}/subscribe/")
        async def subscribe(event_id: int):
            return {"event_id": event_id}

        with TestClient(app) as client, ThreadPoolExecutor(max_workers=40) as pool:
            statuses = list(pool.map(lambda _: client.post("/events/1/subscribe/").status_code, range(40)))
        self.assertEqual(statuses.count(200), 15)
        self.assertEqual(statuses.count(429), 25)

    def test_global_limit_rejects_before_events_and_recovers(self):
        upstream = MagicMock()
        upstream.content = b'{"detail":"ok"}'
        upstream.status_code = 201
        upstream.headers = {"content-type": "application/json"}
        forward = AsyncMock(return_value=upstream)

        with (
            patch.object(main, "validate_config"),
            patch.object(main, "init_firebase"),
            patch.object(main, "close_http_client", new=AsyncMock()),
            patch.object(clients._http_client, "request", new=forward),
            TestClient(main.app) as client,
        ):
            for _ in range(20):
                self.assertEqual(
                    client.post("/events/1/unsubscribe/", json={"email": "a@example.com"}).status_code,
                    201,
                )
            self.assertEqual(forward.await_count, 20)
            for index in range(15):
                response = client.post(
                    f"/events/{index % 2 + 1}/subscribe/",
                    json={"email": f"test{index}@example.com"},
                )
                self.assertEqual(response.status_code, 201)

            rejected = client.post(
                "/events/3/subscribe/",
                json={"email": "rejected@example.com"},
                headers={"Origin": "http://localhost:5172"},
            )
            self.assertEqual(rejected.status_code, 429)
            self.assertEqual(rejected.headers["retry-after"], "1")
            self.assertEqual(rejected.json()["retry_after_seconds"], 1)
            self.assertEqual(rejected.headers["access-control-allow-origin"], "http://localhost:5172")
            self.assertEqual(forward.await_count, 35)

            upstream.status_code = 200
            upstream.content = b"[]"
            self.assertEqual(client.get("/events/").status_code, 200)
            self.assertEqual(forward.await_count, 36)

            time.sleep(1.05)
            upstream.status_code = 201
            self.assertEqual(
                client.post("/events/3/subscribe/", json={"email": "later@example.com"}).status_code,
                201,
            )
            self.assertEqual(forward.await_count, 37)


if __name__ == "__main__":
    unittest.main()
