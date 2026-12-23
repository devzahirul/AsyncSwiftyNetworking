#!/usr/bin/env python3
"""Strict-concurrency ratchet (#69), on the way to Swift 6 language mode.

Reads the log of a library build with `-strict-concurrency=complete`, keeps the diagnostics the
compiler marks "this is an error in the Swift 6 language mode" in the package's sources, and
compares their number per file with .github/concurrency-baseline.txt:

- a file with more than its baseline fails: something new would block Swift 6 mode;
- a file with fewer fails too, asking for the baseline to be lowered, so it only goes down.

When every count is zero, switch the package to Swift 6 language mode and delete the ratchet.

usage: concurrency_ratchet.py <build.log> [--baseline FILE] [--summary FILE]
The baseline holds `<count> <path>` lines, paths relative to Sources/AsyncSwiftyNetworking/;
lines starting with `#` are comments. Standard library only.
"""
import argparse
import collections
import os
import re
import sys

SOURCE_PREFIX = "Sources/AsyncSwiftyNetworking/"
SWIFT6_MARKER = "this is an error in the Swift 6 language mode"
# Colours, and links around diagnostic names: Swift 6.4 writes them even when the output is a file.
TERMINAL_CODES = re.compile(r"\x1b\[[0-9;]*m|\x1b\]8;.*?(?:\x1b\\|\x07)")
DIAGNOSTIC = re.compile(r"^(?P<path>/\S+?\.swift):(?P<line>\d+):(?P<column>\d+): (?:warning|error): (?P<message>.*)$")


def read_diagnostics(log):
    """{relative path: sorted unique (line, column, message)} for Swift 6 blockers in Sources.

    Raises ValueError if the log has Swift 6 diagnostics but none in a format this can read:
    counting those as zero would ask for the baseline to be cleared.
    """
    found = collections.defaultdict(set)
    readable = False
    log = TERMINAL_CODES.sub("", log)
    for raw in log.splitlines():
        match = DIAGNOSTIC.match(raw.strip())
        if not match or SWIFT6_MARKER not in match.group("message"):
            continue
        readable = True
        path = match.group("path")
        index = path.find(SOURCE_PREFIX)
        if index < 0:
            continue
        relative = path[index + len(SOURCE_PREFIX):]
        found[relative].add((int(match.group("line")), int(match.group("column")), match.group("message")))
    if SWIFT6_MARKER in log and not readable:
        raise ValueError("The log has Swift 6 diagnostics in a format this script can't read; update DIAGNOSTIC.")
    return {path: sorted(items) for path, items in found.items()}


def read_baseline(text):
    baseline = {}
    for number, raw in enumerate(text.splitlines(), 1):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        count, _, path = line.partition(" ")
        if not count.isdigit() or not path.strip():
            raise ValueError(f"line {number}: expected '<count> <path>', got {raw!r}")
        baseline[path.strip()] = int(count)
    return baseline


def format_baseline(counts):
    lines = [
        "# Diagnostics per file that block Swift 6 language mode (#69). CI fails if a count rises,",
        "# and asks for it to be lowered when it falls. Regenerate with the job's suggested content.",
    ]
    lines += [f"{count} {path}" for path, count in sorted(counts.items()) if count]
    return "\n".join(lines) + "\n"


def compare(diagnostics, baseline):
    counts = {path: len(items) for path, items in diagnostics.items()}
    paths = sorted(set(counts) | set(baseline))
    rose = [p for p in paths if counts.get(p, 0) > baseline.get(p, 0)]
    fell = [p for p in paths if counts.get(p, 0) < baseline.get(p, 0)]
    return counts, rose, fell


def report(diagnostics, baseline, counts, rose, fell):
    total, allowed = sum(counts.values()), sum(baseline.values())
    out = [
        "## Strict concurrency (Swift 6 readiness)",
        "",
        f"**{total}** diagnostics would be errors in Swift 6 language mode; the baseline allows {allowed}.",
    ]
    if rose:
        out += ["", "**Failed: new diagnostics.** Fix them; don't raise the baseline.", ""]
        for path in rose:
            out.append(f"`{path}`: {counts.get(path, 0)} (baseline {baseline.get(path, 0)})")
            out += ["```"] + [f"{line}:{column}: {message}" for line, column, message in diagnostics.get(path, [])] + ["```"]
    if fell:
        out += ["", "**Fewer diagnostics than the baseline.** Lower `.github/concurrency-baseline.txt` to:", "```",
                format_baseline(counts).rstrip(), "```"]
    if not rose and not fell:
        out += ["", "Passed: matches the baseline."]
    return "\n".join(out) + "\n"


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("log")
    parser.add_argument("--baseline", default=".github/concurrency-baseline.txt")
    parser.add_argument("--summary")
    args = parser.parse_args(argv)

    diagnostics = read_diagnostics(open(args.log).read())
    baseline = read_baseline(open(args.baseline).read()) if os.path.exists(args.baseline) else {}
    counts, rose, fell = compare(diagnostics, baseline)
    text = report(diagnostics, baseline, counts, rose, fell)
    print(text)
    if args.summary:
        with open(args.summary, "a") as out:
            out.write(text)
    if rose:
        print("::error::New code would be an error in Swift 6 language mode; see the job summary.")
    if fell:
        print("::error::Fewer strict-concurrency diagnostics than the baseline: lower .github/concurrency-baseline.txt.")
    return 1 if rose or fell else 0


if __name__ == "__main__":
    sys.exit(main())
