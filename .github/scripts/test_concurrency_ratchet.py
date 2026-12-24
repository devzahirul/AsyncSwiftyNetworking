#!/usr/bin/env python3
"""Tests for concurrency_ratchet.py (#69). Run: python3 -m unittest discover -s .github/scripts"""
import os
import pathlib
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import concurrency_ratchet as ratchet  # noqa: E402

ROOT = "/Users/runner/work/AsyncSwiftyNetworking/AsyncSwiftyNetworking/"
SWIFT6 = "this is an error in the Swift 6 language mode"

# Real diagnostics from a strict build (Swift 6.0.3), plus lines that must be ignored.
LOG = f"""\
{ROOT}Sources/AsyncSwiftyNetworking/NetworkClient.swift:161:13: warning: type 'T' does not conform to the 'Sendable' protocol; {SWIFT6}
{ROOT}Sources/AsyncSwiftyNetworking/NetworkClient.swift:161:13: warning: type 'T' does not conform to the 'Sendable' protocol; {SWIFT6}
{ROOT}Sources/AsyncSwiftyNetworking/NetworkClient.swift:184:69: warning: type 'PaginatedResponse<T>' does not conform to the 'Sendable' protocol; {SWIFT6}
{ROOT}Sources/AsyncSwiftyNetworking/Core/TokenStorage.swift:32:24: warning: static property '_shared' is not concurrency-safe because it is nonisolated global shared mutable state; {SWIFT6}
{ROOT}Sources/AsyncSwiftyNetworking/URLSessionNetworkClient+Convenience.swift:45:5: warning: 'public' modifier is redundant for static method declared in a public extension
{ROOT}Tests/AsyncSwiftyNetworkingTests/Mocks/Mocks.swift:10:5: warning: stored property 'x' of 'Sendable'-conforming class is mutable; {SWIFT6}
    |                  `- warning: instance method 'lock' is unavailable from asynchronous contexts
[12/40] Compiling AsyncSwiftyNetworking NetworkClient.swift
"""


class RatchetTests(unittest.TestCase):

    def test_keeps_only_swift6_blockers_in_sources_deduplicated(self):
        found = ratchet.read_diagnostics(LOG)
        self.assertEqual({path: len(items) for path, items in found.items()},
                         {"NetworkClient.swift": 2, "Core/TokenStorage.swift": 1})

    def test_matching_baseline_passes(self):
        counts, rose, fell = ratchet.compare(ratchet.read_diagnostics(LOG),
                                             {"NetworkClient.swift": 2, "Core/TokenStorage.swift": 1})
        self.assertEqual((rose, fell), ([], []))

    def test_new_diagnostic_fails_and_is_shown(self):
        diagnostics = ratchet.read_diagnostics(LOG)
        baseline = {"NetworkClient.swift": 1, "Core/TokenStorage.swift": 1}
        counts, rose, fell = ratchet.compare(diagnostics, baseline)
        self.assertEqual(rose, ["NetworkClient.swift"])
        text = ratchet.report(diagnostics, baseline, counts, rose, fell)
        self.assertIn("184:69: type 'PaginatedResponse<T>' does not conform", text)

    def test_new_file_with_diagnostics_fails(self):
        counts, rose, fell = ratchet.compare(ratchet.read_diagnostics(LOG), {"NetworkClient.swift": 2})
        self.assertEqual(rose, ["Core/TokenStorage.swift"])

    def test_fixed_diagnostic_asks_for_a_lower_baseline(self):
        diagnostics = ratchet.read_diagnostics(LOG)
        baseline = {"NetworkClient.swift": 2, "Core/TokenStorage.swift": 1, "Auth/AuthService.swift": 4}
        counts, rose, fell = ratchet.compare(diagnostics, baseline)
        self.assertEqual((rose, fell), ([], ["Auth/AuthService.swift"]))
        text = ratchet.report(diagnostics, baseline, counts, rose, fell)
        self.assertIn("1 Core/TokenStorage.swift", text)
        self.assertNotIn("Auth/AuthService.swift\n", text.split("```")[1].split("\n", 1)[1])

    def test_baseline_round_trip_and_comments(self):
        counts = {"NetworkClient.swift": 2, "Core/TokenStorage.swift": 1, "Gone.swift": 0}
        text = ratchet.format_baseline(counts)
        self.assertTrue(text.startswith("#"))
        self.assertEqual(ratchet.read_baseline(text), {"NetworkClient.swift": 2, "Core/TokenStorage.swift": 1})
        with self.assertRaises(ValueError):
            ratchet.read_baseline("two NetworkClient.swift\n")

    def test_exit_status(self):
        with tempfile.TemporaryDirectory() as tmp:
            log, baseline = os.path.join(tmp, "build.log"), os.path.join(tmp, "baseline.txt")
            pathlib.Path(log).write_text(LOG)
            pathlib.Path(baseline).write_text("2 NetworkClient.swift\n1 Core/TokenStorage.swift\n")
            self.assertEqual(ratchet.main([log, "--baseline", baseline]), 0)
            pathlib.Path(baseline).write_text("2 NetworkClient.swift\n")
            self.assertEqual(ratchet.main([log, "--baseline", baseline]), 1)
            pathlib.Path(baseline).write_text("2 NetworkClient.swift\n1 Core/TokenStorage.swift\n3 Other.swift\n")
            self.assertEqual(ratchet.main([log, "--baseline", baseline]), 1)


class ColouredLogTests(unittest.TestCase):
    """Swift 6.4 (Xcode 27) colours its output, with links, even when it's written to a file."""

    LOG = (
        "/w/Sources/AsyncSwiftyNetworking/Core/TokenStorage.swift:62:24: \x1b[1;33mwarning: \x1b[1;39mstatic property "
        "'_shared' is not concurrency-safe; this is an error in the Swift 6 language mode\x1b[0;0m "
        "[#\x1b]8;;https://docs.swift.org/mutable-global-variable\x1b\\MutableGlobalVariable\x1b]8;;\x1b\\]\n"
    )

    def test_diagnostics_are_found(self):
        found = ratchet.read_diagnostics(self.LOG)
        self.assertEqual(list(found), ["Core/TokenStorage.swift"])
        line, column, message = found["Core/TokenStorage.swift"][0]
        self.assertEqual((line, column), (62, 24))
        self.assertNotIn("\x1b", message)

    def test_a_format_it_cannot_read_is_an_error_not_a_clean_result(self):
        with self.assertRaises(ValueError):
            ratchet.read_diagnostics("TokenStorage.swift, line 62: this is an error in the Swift 6 language mode\n")

if __name__ == "__main__":
    unittest.main()
