import unittest
from uuid import uuid4

from tools.ui_test import SUITES, ROOT, destination, diagnostic, verify


class SimulatorTests(unittest.TestCase):
    def test_only_available_supported_phones_are_eligible(self):
        def phone(name, kind="iPhone", available=True):
            return {"name": name, "deviceTypeIdentifier": kind, "isAvailable": available, "udid": str(uuid4())}

        default, custom = phone("iPhone 17"), phone("Disposable")
        key = "com.apple.CoreSimulator.SimRuntime.iOS-"
        devices = {
            key + "iPhone19-27-1": [],
            key + "26-4": [phone("iPhone 17")],
            key + "27-0-iPhone19": [default],
            key + "27-0": [custom, phone("iPhone 17", available=False), phone("iPhone 17", "iPad")],
        }
        self.assertEqual(destination(devices, None), default["udid"])
        self.assertEqual(destination(devices, custom["udid"]), custom["udid"])
        with self.assertRaises(RuntimeError):
            destination(devices, uuid4())

    def test_every_selected_case_must_pass_exactly_once(self):
        case = {"nodeType": "Test Case", "name": "first()", "result": "Passed"}
        verify({"testNodes": [{"children": [case]}]}, ["first"])
        for actual in ([], [case, case], [dict(case, result="Skipped")], [dict(case, name="other()")]):
            with self.assertRaises(RuntimeError):
                verify(actual, ["first"])

    def test_reports_failing_assertions_and_skips_build_noise(self):
        self.assertTrue(diagnostic("JukeboxUITests.swift:47: error: assertion failed"))
        self.assertTrue(diagnostic("Test Case 'Queue test' passed"))
        self.assertFalse(diagnostic("CompileSwift normal arm64"))
        self.assertFalse(diagnostic("    t =   2.0s     Tap the button"))

    def test_suites_match_the_test_target(self):
        source = (ROOT / "UITests/JukeboxUITests.swift").read_text()
        for names in SUITES.values():
            for name in names:
                self.assertEqual(source.count(f"func {name}("), 1, name)
