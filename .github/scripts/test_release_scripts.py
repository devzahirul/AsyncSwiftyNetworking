#!/usr/bin/env python3
"""Tests for the release gate scripts (#75). Run: python3 -m unittest discover -s .github/scripts"""
import json
import os
import pathlib
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import changelog_check  # noqa: E402
import previous_release  # noqa: E402
import public_symbols  # noqa: E402
import release_gate  # noqa: E402

REPO = pathlib.Path(__file__).resolve().parents[2]
LINK = "https://github.com/owner/repo/compare"


class BumpKindTests(unittest.TestCase):

    def test_steps(self):
        self.assertEqual(release_gate.bump_kind("2.1.0", "3.0.0"), "major")
        self.assertEqual(release_gate.bump_kind("2.1.0", "2.2.0"), "minor")
        self.assertEqual(release_gate.bump_kind("2.1.0", "2.1.1"), "patch")
        self.assertEqual(release_gate.bump_kind("v1.0.3", "1.0.4"), "patch")

    def test_not_greater(self):
        self.assertIsNone(release_gate.bump_kind("2.1.0", "2.1.0"))
        self.assertIsNone(release_gate.bump_kind("2.1.0", "2.0.9"))

    def test_prerelease_counts_by_its_core_version(self):
        self.assertEqual(release_gate.bump_kind("2.1.0", "3.0.0-beta.1"), "major")

    def test_rejects_non_versions(self):
        with self.assertRaises(ValueError):
            release_gate.bump_kind("2.1.0", "next")


class PreviousReleaseTests(unittest.TestCase):

    # This repository's tags: the 1.0.x releases have a `v` prefix, later ones don't.
    TAGS = ["v1.0.0", "v1.0.1", "v1.0.2", "v1.0.3", "1.0.4", "2.0.0", "2.1.0", "3.0.0-beta.1", "not-a-version"]

    def test_highest_stable_release_below(self):
        self.assertEqual(previous_release.previous_release("2.2.0", self.TAGS), "2.1.0")
        self.assertEqual(previous_release.previous_release("2.1.0", self.TAGS), "2.0.0")
        self.assertEqual(previous_release.previous_release("1.0.4", self.TAGS), "v1.0.3")

    def test_prereleases_compare_with_the_last_stable_release(self):
        self.assertEqual(previous_release.previous_release("3.0.0-beta.2", self.TAGS), "2.1.0")
        self.assertEqual(previous_release.previous_release("3.0.0", self.TAGS), "2.1.0")

    def test_first_release(self):
        self.assertIsNone(previous_release.previous_release("1.0.0", ["1.0.0"]))


class EvaluateTests(unittest.TestCase):

    BREAK = "API breakage: func Client.remove(id:) has been removed"
    OLD = {"s:a": "Lib.Client.fetch(id:)"}
    NEW = {"s:a": "Lib.Client.fetch(id:)", "s:b": "Lib.Client.count()"}

    def test_break_released_as_minor_fails_and_lists_it(self):
        result = release_gate.evaluate("2.2.0", "2.1.0", [self.BREAK], self.OLD, self.OLD)
        self.assertFalse(result["passed"])
        self.assertEqual(result["required"], "major")
        self.assertIn(self.BREAK, release_gate.summary(result))

    def test_break_released_as_major_passes(self):
        self.assertTrue(release_gate.evaluate("3.0.0", "2.1.0", [self.BREAK], self.OLD, self.OLD)["passed"])

    def test_addition_released_as_patch_fails(self):
        result = release_gate.evaluate("2.1.1", "2.1.0", [], self.OLD, self.NEW)
        self.assertFalse(result["passed"])
        self.assertEqual(result["required"], "minor")
        self.assertEqual(result["added"], ["Lib.Client.count()"])

    def test_addition_released_as_minor_passes(self):
        self.assertTrue(release_gate.evaluate("2.2.0", "2.1.0", [], self.OLD, self.NEW)["passed"])

    def test_no_changes_released_as_patch_passes(self):
        self.assertTrue(release_gate.evaluate("2.1.1", "2.1.0", [], self.OLD, self.OLD)["passed"])

    def test_version_not_greater_fails(self):
        self.assertFalse(release_gate.evaluate("2.1.0", "2.1.0", [], self.OLD, self.OLD)["passed"])

    def test_reads_the_tool_output(self):
        output = "Build complete!\n\n1 breaking change detected in Lib:\n  💔 " + self.BREAK + "\n"
        self.assertEqual(release_gate.read_breaks(output), [self.BREAK])
        self.assertEqual(release_gate.read_breaks("No breaking changes detected in Lib\n"), [])

    def test_enforce_sets_the_exit_status(self):
        with tempfile.TemporaryDirectory() as tmp:
            paths = {}
            for name, content in {"breaks": "  💔 " + self.BREAK + "\n", "old": "s:a\tLib.f\n", "new": "s:a\tLib.f\n"}.items():
                paths[name] = os.path.join(tmp, name)
                pathlib.Path(paths[name]).write_text(content)
            args = ["--version", "2.2.0", "--previous", "2.1.0", "--breaks", paths["breaks"],
                    "--old-symbols", paths["old"], "--new-symbols", paths["new"]]
            self.assertEqual(release_gate.main(args + ["--enforce"]), 1)
            self.assertEqual(release_gate.main(args), 0, "a dry run only reports")
            outputs = os.path.join(tmp, "outputs")
            release_gate.main(args + ["--outputs", outputs])
            self.assertEqual(pathlib.Path(outputs).read_text(), "breaks=1\nadded=0\nrequired=major\npassed=false\n")


class PublicSymbolsTests(unittest.TestCase):

    def test_lists_public_and_open_symbols_only(self):
        graph = {"module": {"name": "Lib"}, "symbols": [
            {"accessLevel": "public", "identifier": {"precise": "s:1"}, "pathComponents": ["Client", "fetch(id:)"]},
            {"accessLevel": "open", "identifier": {"precise": "s:2"}, "pathComponents": ["Base"]},
            {"accessLevel": "internal", "identifier": {"precise": "s:3"}, "pathComponents": ["Hidden"]},
        ]}
        with tempfile.TemporaryDirectory() as tmp:
            pathlib.Path(tmp, "Lib.symbols.json").write_text(json.dumps(graph))
            self.assertEqual(public_symbols.public_symbols(tmp), {"s:1": "Lib.Client.fetch(id:)", "s:2": "Lib.Base"})


class ChangelogTests(unittest.TestCase):

    def changelog(self, unreleased="", version_heading="## [2.2.0] - 2026-12-10", version_body="- Added a thing.\n",
                  links=None):
        links = links if links is not None else [
            f"[Unreleased]: {LINK}/2.2.0...HEAD", f"[2.2.0]: {LINK}/2.1.0...2.2.0", f"[2.1.0]: {LINK}/2.0.0...2.1.0",
        ]
        return ("# Changelog\n\n## [Unreleased]\n\n" + unreleased + "\n" + version_heading + "\n\n" + version_body
                + "\n## [2.1.0] - 2026-12-02\n\n- Old.\n\n" + "\n".join(links) + "\n")

    def test_ready_changelog_passes(self):
        self.assertEqual(changelog_check.check(self.changelog(), "2.2.0", "2.1.0"), [])

    def test_unreleased_entries_left_behind(self):
        problems = changelog_check.check(self.changelog(unreleased="- Forgot to move.\n"), "2.2.0", "2.1.0")
        self.assertTrue(any("Unreleased" in p for p in problems), problems)

    def test_missing_or_bad_date(self):
        self.assertTrue(changelog_check.check(self.changelog(version_heading="## [2.2.0]"), "2.2.0", "2.1.0"))
        bad = changelog_check.check(self.changelog(version_heading="## [2.2.0] - 2026-13-40"), "2.2.0", "2.1.0")
        self.assertTrue(any("valid date" in p for p in bad), bad)

    def test_empty_section(self):
        problems = changelog_check.check(self.changelog(version_body="Nothing yet.\n"), "2.2.0", "2.1.0")
        self.assertTrue(any("no entries" in p for p in problems), problems)

    def test_stale_links(self):
        stale = [f"[Unreleased]: {LINK}/2.1.0...HEAD", f"[2.1.0]: {LINK}/2.0.0...2.1.0"]
        problems = changelog_check.check(self.changelog(links=stale), "2.2.0", "2.1.0")
        self.assertEqual(len(problems), 2, problems)

    def test_missing_section(self):
        self.assertTrue(changelog_check.check(self.changelog(), "2.3.0", "2.2.0"))

    def test_prerelease_without_section_passes(self):
        self.assertEqual(changelog_check.check(self.changelog(unreleased="- Work.\n"), "3.0.0-beta.1", "2.2.0"), [])

    def test_this_repository_changelog(self):
        text = (REPO / "CHANGELOG.md").read_text()
        # The released 2.1.0 section is well formed. (Only Unreleased entries added since, and the
        # compare links moving on to a later release, may differ.)
        problems = changelog_check.check(text, "2.1.0", "2.0.0")
        self.assertTrue(all("Unreleased" in p for p in problems), problems)
        # A version with no section fails, whatever has been released since.
        self.assertTrue(changelog_check.check(text, "99.0.0", "2.1.0"))


if __name__ == "__main__":
    unittest.main()
