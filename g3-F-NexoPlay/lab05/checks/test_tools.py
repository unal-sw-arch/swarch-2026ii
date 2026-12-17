"""Deterministic checks for measurement correctness; no network or Docker."""
import importlib.util
from pathlib import Path
import unittest
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]


def module(name):
    spec = importlib.util.spec_from_file_location(name, ROOT / "scripts" / f"{name}.py")
    result = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(result)
    return result


hls = module("inspect_video")
analysis = module("analyze_jtl")


class HlsTests(unittest.TestCase):
    def test_resolves_actual_relative_variant_and_signed_segment_query(self):
        master = "http://localhost:8082/videos/v/hls/master.m3u8"
        media, bandwidth = hls.rendition("#EXTM3U\n#EXT-X-STREAM-INF:RESOLUTION=1280x720,BANDWIDTH=123\n720p/index.m3u8?token=x\n", master)
        self.assertEqual(media, "http://localhost:8082/videos/v/hls/720p/index.m3u8?token=x")
        self.assertEqual(bandwidth, 123)
        result = hls.segments("#EXTM3U\n#EXTINF:3.92,\nactual-name.ts?key=a%2Fb\n#EXT-X-ENDLIST\n", media)
        self.assertEqual(result[0]["url"], "http://localhost:8082/videos/v/hls/720p/actual-name.ts?key=a%2Fb")
        self.assertEqual(result[0]["duration_s"], 3.92)

    def test_rejects_missing_720p_or_foreign_origin(self):
        with self.assertRaises(ValueError):
            hls.rendition("#EXTM3U\n#EXT-X-STREAM-INF:RESOLUTION=854x480\n480p/index.m3u8", "http://a/master.m3u8")
        with self.assertRaises(ValueError):
            hls.resolve("http://a/master.m3u8", "http://replica:8082/segment.ts")
        with self.assertRaises(ValueError):
            hls.segments("#EXTM3U\n#EXTINF:NaN,\na.ts\n#EXT-X-ENDLIST", "http://a/index.m3u8")


class MeasurementTests(unittest.TestCase):
    def test_complete_valid_fixture_passes_but_functional_override_cannot(self):
        # Synthetic unit fixture only; never exported as a benchmark result.
        rows = [{"label": "preflight", "success": "true"}]
        for timestamp in range(60000, 360000, 4000):
            common = {"success": "true", "responseCode": "200", "phase": "steady", "measurement": "performance",
                "timeStamp": str(timestamp), "test_start_ms": "0", "grpThreads": "1", "backend": "direct", "body_bytes": "1000"}
            rows.append({**common, "label": "segment", "elapsed": "50", "segment_duration_s": "4"})
            if timestamp % 60000 == 0:
                for label in ("playlist_master", "playlist_720p"):
                    rows.append({**common, "label": label, "elapsed": "10"})
        self.assertTrue(analysis.analyze(rows, users=1)["accepted"])
        for row in rows[1:]:
            row["measurement"] = "functional"
        self.assertFalse(analysis.analyze(rows, users=1)["accepted"])

    def test_fast_first_byte_does_not_hide_slow_complete_download(self):
        rows = [{"label": "preflight", "success": "true"}]
        for timestamp in range(60000, 360000, 4000):
            common = {"success": "true", "responseCode": "200", "phase": "steady", "measurement": "performance",
                "timeStamp": str(timestamp), "test_start_ms": "0", "grpThreads": "200", "backend": "streaming1", "body_bytes": "1000"}
            rows.append({**common, "label": "segment", "elapsed": "1200", "Latency": "1", "segment_duration_s": "4"})
            rows.append({**common, "label": "playlist_master", "elapsed": "10"})
        result = analysis.analyze(rows)
        self.assertEqual(result["segment_p95_elapsed_ms"], 1200)
        self.assertFalse(result["checks"]["segment_p95_ms_at_most_1000"])
        self.assertFalse(result["accepted"])

    def test_smoke_and_missing_steady_data_cannot_pass(self):
        result = analysis.analyze([{"label": "preflight", "success": "false"}])
        self.assertFalse(result["accepted"])
        self.assertFalse(result["checks"]["preflight_succeeded"])
        self.assertIsNone(result["segment_p95_elapsed_ms"])

    def test_jmx_downloads_bodies_and_uses_real_uris_without_automatic_retries(self):
        root = ET.parse(ROOT / "jmeter" / "streaming-playback.jmx").getroot()
        samplers = root.findall(".//HTTPSamplerProxy")
        self.assertEqual({node.attrib["testname"] for node in samplers}, {"catalog", "playlist_master", "playlist_720p", "segment"})
        segment = next(node for node in samplers if node.attrib["testname"] == "segment")
        self.assertEqual(segment.find("stringProp[@name='HTTPSampler.path']").text, "${segment_url}")
        self.assertFalse(root.findall(".//ResultCollector"), "No GUI listeners in the load plan")
        self.assertIn("httpclient4.retrycount=0", (ROOT / "jmeter" / "lab05.properties").read_text())


if __name__ == "__main__":
    unittest.main()
