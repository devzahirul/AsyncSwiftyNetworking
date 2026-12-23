#!/usr/bin/env python3
"""Checks that every macOS job chooses its Xcode, instead of using the image's default (#68).

A job's `runs-on`, `name` and Xcode version can't share a variable in GitHub Actions, so these
tests keep them in step.
"""
import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
WORKFLOWS = ROOT / ".github/workflows"
# Runner label -> the macOS version it runs. The Xcode 27 image is named after Xcode.
RUNNERS = {"macos-15": "macOS 15", "macos-26": "macOS 26", "xcode-27": "macOS 27"}
OLDEST, NEWEST = ("16.0", "macos-15"), ("27.2", "xcode-27")


def mac_jobs(text):
    """(job id, block) for each job in a workflow that runs on macOS."""
    jobs = text.split("\njobs:\n", 1)[1]
    blocks = re.split(r"^  (?=[\w-]+:\s*$)", jobs, flags=re.M)[1:]
    for block in blocks:
        if re.search(r"^    runs-on: .*(macos|xcode|matrix)", block, re.M):
            yield block.split(":", 1)[0], block


def toolchains(block):
    """(Xcode version, runner) pairs a job runs with, from its matrix if it has one."""
    if "matrix.xcode" in block:
        return re.findall(r'xcode: "([\d.]+)",? *\n? *runner: ([\w-]+)', block)
    return [(re.search(r'uses: \./\.github/actions/select-xcode\n        with:\n          version: "([\d.]+)"', block).group(1),
             re.search(r"^    runs-on: ([\w-]+)", block, re.M).group(1))]


class ToolchainTests(unittest.TestCase):

    def jobs(self):
        found = [(path.name, name, block) for path in sorted(WORKFLOWS.glob("*.yml")) for name, block in mac_jobs(path.read_text())]
        self.assertGreater(len(found), 7, "no macOS jobs found: has the workflows' layout changed?")
        return found

    def test_every_macos_job_selects_an_xcode(self):
        for workflow, name, block in self.jobs():
            with self.subTest(workflow=workflow, job=name):
                self.assertIn("uses: ./.github/actions/select-xcode", block)
                self.assertTrue(toolchains(block))
                for _, runner in toolchains(block):
                    self.assertIn(runner, RUNNERS)

    def test_ci_names_say_which_toolchain_ran(self):
        for name, block in mac_jobs((WORKFLOWS / "ci.yml").read_text()):
            with self.subTest(job=name):
                (xcode, runner), = toolchains(block)
                self.assertIn(f"(Xcode {xcode}, {RUNNERS[runner]})", re.search(r"name: (.*)", block).group(1))

    def test_pull_requests_run_the_suite_on_the_oldest_and_newest_xcode(self):
        jobs = dict(mac_jobs((WORKFLOWS / "ci.yml").read_text()))
        self.assertEqual(toolchains(jobs["spm"]), [OLDEST])
        self.assertEqual(toolchains(jobs["thread-sanitizer"]), [NEWEST])

    def test_contributing_lists_every_version(self):
        text = (ROOT / "CONTRIBUTING.md").read_text()
        for _, _, block in self.jobs():
            for xcode, runner in toolchains(block):
                self.assertIn(f"| {xcode} | `{runner}` |", text)


if __name__ == "__main__":
    unittest.main()
