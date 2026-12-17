"""Read-only HLS qualification/characterization. Python 3, no dependencies."""
import argparse
import json
import math
import re
import statistics
from urllib.parse import urljoin, urlsplit
from urllib.request import Request, urlopen


def resolve(base, reference):
    target = urljoin(base, reference.strip())
    left, right = urlsplit(base), urlsplit(target)
    def origin(uri):
        return uri.scheme, uri.hostname, uri.port or (443 if uri.scheme == "https" else 80)
    if origin(left) != origin(right) or right.username or right.fragment:
        raise ValueError(f"Media URI escaped the public origin: {target}")
    return target


def rendition(text, master, height=720):
    lines = [line.strip() for line in text.splitlines() if line.strip()]
    if not lines or lines[0] != "#EXTM3U":
        raise ValueError("Invalid master playlist")
    for index, line in enumerate(lines):
        if not line.startswith("#EXT-X-STREAM-INF:"):
            continue
        attributes = line.split(":", 1)[1]
        resolution = re.search(r"(?:^|,)RESOLUTION=(\d+)x(\d+)", attributes)
        if resolution and int(resolution[2]) == height:
            bandwidth = re.search(r"(?:^|,)BANDWIDTH=(\d+)", attributes)
            for uri in lines[index + 1:]:
                if uri.startswith("#EXT-X-STREAM-INF:"):
                    break
                if not uri.startswith("#"):
                    return resolve(master, uri), int(bandwidth[1]) if bandwidth else None
    raise ValueError(f"No {height}p rendition")


def segments(text, playlist):
    lines = [line.strip() for line in text.splitlines() if line.strip()]
    if not lines or lines[0] != "#EXTM3U" or "#EXT-X-ENDLIST" not in lines:
        raise ValueError("Expected a complete VOD playlist")
    result, duration = [], None
    for line in lines:
        if line.startswith(("#EXT-X-KEY:", "#EXT-X-MAP:", "#EXT-X-BYTERANGE:")):
            raise ValueError("Expected unencrypted MPEG-TS segments")
        if line.startswith("#EXTINF:"):
            duration = float(line[8:].split(",")[0])
            if not math.isfinite(duration) or duration <= 0:
                raise ValueError("Invalid EXTINF")
        elif not line.startswith("#"):
            if duration is None:
                raise ValueError("Segment without EXTINF")
            result.append({"url": resolve(playlist, line), "duration_s": duration})
            duration = None
    if not result or duration is not None:
        raise ValueError("Empty/incomplete playlist")
    return result


def request(url, method="GET"):
    with urlopen(Request(url, method=method, headers={"Accept-Encoding": "identity"}), timeout=10) as response:
        # HTTP field names are case-insensitive; HAProxy may emit lowercase.
        return response.status, response.headers, response.read(), response.url


def inspect(base, video_id, sample_count=3, all_heads=False):
    base = base.rstrip("/")
    status, _, body, _ = request(f"{base}/videos/{video_id}")
    detail = json.loads(body)
    if status != 200 or detail["id"] != video_id:
        raise ValueError("Unexpected video detail")
    master = f"{base}/videos/{video_id}/hls/master.m3u8"
    _, headers, body, final = request(master)
    if final != master or "mpegurl" not in headers.get("Content-Type", "").lower():
        raise ValueError("Unexpected master origin or content type")
    media, advertised = rendition(body.decode("utf-8"), master)
    _, headers, body, final = request(media)
    if final != media or "mpegurl" not in headers.get("Content-Type", "").lower():
        raise ValueError("Unexpected media origin or content type")
    entries = segments(body.decode("utf-8"), media)
    duration = sum(entry["duration_s"] for entry in entries)
    measurements = []
    for entry in entries[:sample_count]:
        _, headers, data, final = request(entry["url"])
        if final != entry["url"] or "video/mp2t" not in headers.get("Content-Type", "").lower():
            raise ValueError("Unexpected segment origin or content type")
        if len(data) < 188 or data[0] != 0x47 or (len(data) >= 376 and data[188] != 0x47):
            raise ValueError("Invalid MPEG-TS sync bytes")
        measurements.append({**entry, "bytes": len(data), "mbps": len(data) * 8 / entry["duration_s"] / 1e6})
    total_bytes = None
    if all_heads:
        total_bytes = 0
        for entry in entries:
            _, headers, _, _ = request(entry["url"], "HEAD")
            size = int(headers.get("Content-Length", "0"))
            if size <= 0:
                raise ValueError("Missing segment Content-Length")
            total_bytes += size
    mean_duration = duration / len(entries)
    return {
        "video_id": video_id, "base_url": base, "metadata_duration_s": detail["durationSeconds"],
        "media_duration_s": duration, "eligible_10_min_720p": min(detail["durationSeconds"], duration) >= 600,
        "master_url": master, "rendition_url": media, "segment_count": len(entries),
        "mean_segment_duration_s": mean_duration, "segment_requests_per_s_at_200_users": 200 / mean_duration,
        "advertised_peak_bandwidth_bps": advertised, "sampled_segments": measurements,
        "sample_mean_mbps": statistics.mean(item["mbps"] for item in measurements) if measurements else None,
        "all_segment_body_bytes": total_bytes,
        "exact_mean_media_mbps": total_bytes * 8 / duration / 1e6 if total_bytes is not None else None,
        "note": "CRF output: sample bitrate is not an exact full-video mean; use --all-heads for all segment sizes."
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base-url", default="http://127.0.0.1:8082")
    parser.add_argument("--video-id")
    parser.add_argument("--sample-segments", type=int, default=3)
    parser.add_argument("--all-heads", action="store_true")
    parser.add_argument("--allow-short", action="store_true", help="Functional smoke only; does not qualify a performance video")
    args = parser.parse_args()
    if not 0 <= args.sample_segments <= 10:
        parser.error("--sample-segments must be between 0 and 10")
    identifier = args.video_id
    if not identifier:
        items, cursor = [], None
        while True:
            url = f"{args.base_url.rstrip('/')}/videos?limit=100" + (f"&cursor={cursor}" if cursor else "")
            page = json.loads(request(url)[2])
            items.extend(page["items"])
            cursor = page.get("nextCursor")
            if not cursor:
                break
        candidates = [item for item in items if (item.get("durationSeconds") or 0) >= 600]
        if not candidates:
            print(json.dumps({"eligible": False, "catalog_items": len(items),
                "longest_duration_s": max((item.get("durationSeconds") or 0 for item in items), default=0),
                "reason": "No real COMPLETED video of at least 600 seconds found; no load started."}, indent=2))
            return 2
        for item in candidates:
            try:
                result = inspect(args.base_url, item["id"], args.sample_segments, args.all_heads)
                if result["eligible_10_min_720p"]:
                    print(json.dumps(result, indent=2)); return 0
            except ValueError:
                continue
        raise ValueError("No qualifying ten-minute 720p video among the completed candidates")
    result = inspect(args.base_url, identifier, args.sample_segments, args.all_heads)
    print(json.dumps(result, indent=2))
    return 0 if result["eligible_10_min_720p"] or args.allow_short else 2


if __name__ == "__main__":
    raise SystemExit(main())
