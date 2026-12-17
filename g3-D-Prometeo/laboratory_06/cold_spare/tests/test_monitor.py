"""Pruebas del monitor del repuesto frío, sin red ni Docker."""
from __future__ import annotations

import io
import json
from pathlib import Path
import sys
import tempfile
from types import SimpleNamespace
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import monitor  # noqa: E402
from lab06_common import EventLog, compose_command  # noqa: E402


class FakeClock:
    def __init__(self):
        self.now = 0.0

    def monotonic(self):
        return self.now

    def sleep(self, seconds):
        self.now += seconds


def scripted_probe(responses):
    """Devuelve las respuestas en orden y repite la última."""
    queue = list(responses)

    def probe():
        return queue.pop(0) if len(queue) > 1 else queue[0]
    return probe


class StopProbing(Exception):
    """Corta el bucle infinito del monitor cuando se agotan las respuestas."""


def finite_probe(responses):
    queue = list(responses)

    def probe():
        if not queue:
            raise StopProbing
        return queue.pop(0)
    return probe


def build(responses, *, threshold=3, restore_timeout=30.0, activate=None):
    clock = FakeClock()
    log = EventLog(stream=io.StringIO(), clock=lambda: f"t={clock.now:.1f}")
    calls = []
    monitor_ = monitor.ColdSpareMonitor(
        scripted_probe(responses), activate or (lambda: calls.append(clock.now)), log,
        interval=2.0, threshold=threshold, restore_timeout=restore_timeout,
        sleep=clock.sleep, monotonic=clock.monotonic)
    return monitor_, log, calls


def events(log):
    return [record["event"] for record in log.records]


OK, DOWN, GATEWAY_ERROR, DEPENDENCY = (200, None), (None, "ConnectionRefusedError"), (502, None), (503, None)


class ClassifyTests(unittest.TestCase):
    def test_states(self):
        self.assertEqual(monitor.classify(200, None), "ok")
        self.assertEqual(monitor.classify(503, None), "dependency_down")
        self.assertEqual(monitor.classify(502, None), "unreachable")
        self.assertEqual(monitor.classify(504, None), "unreachable")
        self.assertEqual(monitor.classify(None, "TimeoutError"), "unreachable")
        self.assertEqual(monitor.classify(404, None), "unexpected")


class MonitorTests(unittest.TestCase):
    def test_activates_after_threshold_and_reports_restoration(self):
        monitor_, log, calls = build([OK, DOWN, GATEWAY_ERROR, DOWN, DOWN, OK])
        self.assertEqual(monitor_.run(), 0)
        self.assertEqual(len(calls), 1)
        self.assertEqual(events(log), [
            "watching", "probe_failed", "probe_failed", "probe_failed", "fault_detected",
            "spare_activation_started", "spare_activation_finished",
            "waiting_for_spare", "restored"])
        restored = log.records[-1]
        self.assertEqual(restored["seconds_since_activation"], 4.0)

    def test_dependency_outage_never_activates_the_spare(self):
        # Muchos 503 (MongoDB caído) y un único fallo de transporte: sin failover.
        monitor_, log, calls = build([OK])
        monitor_.probe = finite_probe([DEPENDENCY] * 5 + [DOWN, DEPENDENCY, OK])
        with self.assertRaises(StopProbing):
            monitor_.run()
        self.assertEqual(calls, [])
        self.assertNotIn("fault_detected", events(log))
        self.assertEqual(events(log).count("probe_ignored"), 5)

    def test_a_success_resets_the_failure_counter(self):
        monitor_, log, calls = build([OK])
        monitor_.probe = finite_probe([DOWN, DOWN, OK, DOWN, DOWN, OK])
        with self.assertRaises(StopProbing):
            monitor_.run()
        self.assertEqual(calls, [])
        self.assertEqual(events(log).count("probe_recovered"), 2)

    def test_restore_timeout_fails_after_activation(self):
        monitor_, log, calls = build([DOWN], restore_timeout=5.0)
        self.assertEqual(monitor_.run(), 1)
        self.assertEqual(len(calls), 1)
        self.assertEqual(events(log)[-1], "restore_timeout")

    def test_activation_failure_is_logged_and_stops(self):
        def broken():
            raise RuntimeError("compose failed")
        monitor_, log, _ = build([DOWN], activate=broken)
        self.assertEqual(monitor_.run(), 1)
        self.assertEqual(log.records[-1]["event"], "spare_activation_failed")
        self.assertIn("compose failed", log.records[-1]["error"])

    def test_rejects_invalid_parameters(self):
        with self.assertRaises(ValueError):
            monitor.ColdSpareMonitor(lambda: OK, lambda: None, EventLog(stream=io.StringIO()),
                                     threshold=0)


class ProbeTests(unittest.TestCase):
    def test_network_errors_become_unreachable(self):
        class Broken:
            def request(self, method, path):
                raise ConnectionRefusedError()
        self.assertEqual(monitor.health_probe(Broken())(), (None, "ConnectionRefusedError"))

    def test_status_is_returned(self):
        class Healthy:
            def request(self, method, path):
                assert (method, path) == ("GET", "/api/v1/reports/health")
                return 200, {}, {"status": "ok"}
        self.assertEqual(monitor.health_probe(Healthy())(), (200, None))


class EventLogTests(unittest.TestCase):
    def test_writes_jsonl_with_timestamp(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "events.jsonl"
            stream = io.StringIO()
            log = EventLog(path, stream=stream, clock=lambda: "2026-12-14T00:00:00.000Z")
            log.write("fault_detected", consecutive_failures=3)
            line = path.read_text(encoding="utf-8").strip()
            self.assertEqual(json.loads(line), {"ts": "2026-12-14T00:00:00.000Z",
                                                "event": "fault_detected",
                                                "consecutive_failures": 3})
            self.assertEqual(stream.getvalue().strip(), line)


class ComposeCommandTests(unittest.TestCase):
    def test_uses_stack_files_and_cold_spare_profile(self):
        stack = SimpleNamespace(stack_dir=Path("/srv/prometeo"), local_dir=Path("/srv/prometeo/.local"),
                                project="prometeologin")
        command = compose_command(stack, "up", "--detach", "reports-spare")
        self.assertEqual(command[:2], ["docker", "compose"])
        self.assertIn(str(Path("/srv/prometeo/docker-compose.yml")), command)
        self.assertIn(str(Path("/srv/prometeo/.local/dev.env")), command)
        self.assertEqual(command[command.index("--project-name") + 1], "prometeologin")
        self.assertEqual(command[command.index("--profile") + 1], "cold-spare")
        self.assertEqual(command[-3:], ["up", "--detach", "reports-spare"])


if __name__ == "__main__":
    unittest.main(verbosity=2)
