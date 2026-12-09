"""Offline: validates the actual XML wiring; never contacts a server."""
from pathlib import Path
import unittest
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parent


class PlanTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.plan = ET.parse(ROOT / "order_flow.jmx")

    def test_jmeter_version_and_groups(self):
        self.assertEqual(self.plan.getroot().get("jmeter"), "5.6.3")
        self.assertEqual(len(self.plan.findall(".//SetupThreadGroup")), 1)
        self.assertEqual(len(self.plan.findall(".//PostThreadGroup")), 1)
        self.assertEqual(len(self.plan.findall(".//ThreadGroup")), 2)

    def test_no_listeners_or_native_http_with_permissive_hostname(self):
        self.assertEqual(self.plan.findall(".//ResultCollector"), [])
        self.assertEqual(self.plan.findall(".//HTTPSamplerProxy"), [])

    def test_error_cuts_iteration(self):
        groups = self.plan.findall(".//ThreadGroup")
        for group in groups:
            self.assertEqual(group.find("./stringProp[@name='ThreadGroup.on_sample_error']").text,
                             "startnextloop")

    def test_three_steps_per_group_and_no_secrets_inline(self):
        samplers = self.plan.findall(".//JSR223Sampler")
        self.assertEqual(len(samplers), 8)  # setup, 2 * 3 operations, teardown
        self.assertEqual(len(self.plan.findall(".//JSR223PreProcessor")), 6)
        for sampler in samplers:
            self.assertTrue(sampler.find("./stringProp[@name='filename']").text)
            self.assertFalse(sampler.find("./stringProp[@name='script']").text)
        source = (ROOT / "order_flow.jmx").read_text()
        self.assertNotIn("password", source)
        self.assertNotIn("Authorization", source)

    def test_jtl_profile_has_no_payload_channels(self):
        settings = dict(line.split("=", 1) for line in
                        (ROOT / "safe_results.properties").read_text().splitlines()
                        if line and not line.startswith("#"))
        for field in ("response_data", "response_data.on_error", "samplerData",
                      "requestHeaders", "responseHeaders", "url", "response_message",
                      "assertion_results_failure_message"):
            self.assertEqual(settings[f"jmeter.save.saveservice.{field}"], "false")
        self.assertNotIn("sample_variables", settings)
        self.assertEqual(settings["jmeterengine.nongui.port"], "0")

    def test_logging_has_no_appenders_or_enabled_root(self):
        logging = ET.parse(ROOT / "quiet_log4j2.xml")
        self.assertEqual(logging.findall(".//Appenders"), [])
        self.assertEqual(logging.find(".//Root").get("level"), "OFF")


if __name__ == "__main__":
    unittest.main()
