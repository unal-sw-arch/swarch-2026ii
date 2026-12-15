"""Fail fast unless the public Events endpoint has a published event."""

import json
from urllib.request import urlopen


def main() -> None:
    with urlopen("http://127.0.0.1:8000/events/", timeout=5) as response:
        if response.status != 200:
            raise SystemExit(f"Gateway returned HTTP {response.status} for /events/")
        payload = json.load(response)

    events = payload if isinstance(payload, list) else payload.get("results", [])
    published = [
        event
        for event in events
        if isinstance(event, dict) and event.get("published") is True
    ]
    if not published:
        raise SystemExit("Load test requires at least one published event at GET /events/")

    print(f"Load-test dataset ready: {len(published)} published event(s).")


if __name__ == "__main__":
    main()
