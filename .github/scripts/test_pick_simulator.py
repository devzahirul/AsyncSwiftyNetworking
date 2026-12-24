#!/usr/bin/env python3
"""Tests for pick_simulator.py (#68)."""
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import pick_simulator  # noqa: E402

PREFIX = "com.apple.CoreSimulator.SimRuntime."


def devices(*versions):
    listed = {f"{PREFIX}iOS-{v.replace('.', '-')}": [
        {"name": "iPad Air", "udid": f"pad-{v}"}, {"name": "iPhone 17", "udid": v}, {"name": "iPhone Air", "udid": f"air-{v}"}
    ] for v in versions}
    listed[f"{PREFIX}watchOS-99-0"] = [{"name": "iPhone lookalike", "udid": "watch"}]
    return listed


class PickSimulatorTests(unittest.TestCase):

    def picked(self, sdk, *versions):
        found = pick_simulator.pick(devices(*versions), pick_simulator.version(sdk))
        return found and found[1]["udid"]

    def test_picks_the_sdks_own_version(self):
        self.assertEqual(self.picked("27.2", "27.0", "27.3", "27.2"), "27.2")

    def test_never_another_version(self):
        # Xcode 16.0 (SDK 18.0) refused an iOS 18.5 simulator: "iOS 18.0 is not installed".
        self.assertIsNone(self.picked("18.0", "18.5", "18.6", "26.2"))
        self.assertIsNone(self.picked("27.2", "26.9", "26.10"))

    def test_no_iphone(self):
        self.assertIsNone(self.picked("27.2"))


if __name__ == "__main__":
    unittest.main()
