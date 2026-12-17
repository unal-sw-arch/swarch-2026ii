"""Launcher regressions: local processes only, no JMeter/network/credentials."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

from run_jmeter import (GeneratorStopUnconfirmed, PreflightError, bounded_process, child_environment,
                        execution_budget, initialize_outputs, trusted_launcher)


class LauncherTests(unittest.TestCase):
    def test_unconfirmed_os_stop_is_not_reported_as_cleanup_success(self):
        # Entirely mocked process/signal calls; never address a real PID.
        with patch("run_jmeter.subprocess.Popen") as create, patch("run_jmeter.os.killpg"):
            process = create.return_value
            process.pid, process.returncode = 12345, None
            process.wait.side_effect = subprocess.TimeoutExpired("offline-only", 1)
            with self.assertRaises(GeneratorStopUnconfirmed):
                bounded_process(["offline-only"], environment={}, timeout=1)

    def test_outputs_are_exclusive_private_csvs_with_headers(self):
        with tempfile.TemporaryDirectory(dir="/tmp/opencode") as name:
            jtl, phases = Path(name) / "samples.csv", Path(name) / "phases.csv"
            initialize_outputs(jtl, phases)
            self.assertTrue(jtl.read_text().startswith("timeStamp,elapsed,label,"))
            self.assertEqual(jtl.stat().st_mode & 0o777, 0o600)
            original = jtl.read_bytes()
            with self.assertRaises(FileExistsError):
                initialize_outputs(jtl, phases)
            self.assertEqual(jtl.read_bytes(), original)

    def test_custom_setenv_is_rejected(self):
        # Fake layout only; no executable or distribution is run.
        with tempfile.TemporaryDirectory(dir="/tmp/opencode") as name:
            directory = Path(name) / "bin"
            directory.mkdir()
            launcher = directory / "jmeter"
            launcher.touch()
            (directory / "ApacheJMeter.jar").touch()
            self.assertEqual(trusted_launcher(launcher), launcher)
            (directory / "setenv.sh").touch()
            with self.assertRaises(PreflightError):
                trusted_launcher(launcher)

    def test_budget_includes_logins_both_drains_and_margin(self):
        self.assertEqual(execution_budget(duration=180, warmup=30), 690)
        self.assertEqual(execution_budget(duration=60, warmup=0), 525)

    def test_environment_is_allowlisted_not_a_partial_denylist(self):
        injected = dict.fromkeys(("JMETER_HOME", "JMETER_LANGUAGE", "HEAP", "GC_ALGO",
                                  "VERBOSE_GC", "RUN_IN_DOCKER", "JMETER_COMPLETE_ARGS",
                                  "JAVA_TOOL_OPTIONS", "JDK_JAVA_OPTIONS", "_JAVA_OPTIONS",
                                  "JMETER_OPTS", "UNRECOGNIZED_AGENT_CHANNEL"), "INJECTED")
        injected.update(PATH=os.defpath, PROMETEO_PERF_TRUSTSTORE_PASSWORD="offline-only")
        environment = child_environment(Path("/offline/jdk"), injected)
        self.assertEqual(environment["JAVA_HOME"], "/offline/jdk")
        self.assertFalse(any(environment.get(key) == "INJECTED" for key in injected))
        self.assertIn("-XX:-HeapDumpOnOutOfMemoryError", environment["JVM_ARGS"])

    def test_process_timeout_terminates_own_process_group(self):
        start = time.monotonic()
        with self.assertRaises(subprocess.TimeoutExpired):
            bounded_process([sys.executable, "-c",
                             "import threading; threading.Event().wait()"],
                            environment=os.environ.copy(), timeout=0.05)
        self.assertLess(time.monotonic() - start, 3)


if __name__ == "__main__":
    unittest.main()
