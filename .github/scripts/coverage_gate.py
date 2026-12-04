#!/usr/bin/env python3
"""Coverage gate for AsyncSwiftyNetworking (#92).

Reads an LCOV report, leaves out the files in .github/coverage/exclusions.txt and the source
lines marked `coverage:ignore`, and fails if line coverage of what's left is below the minimum
in .github/coverage/minimum.txt. The minimum only goes up: raise it when coverage improves.

Two kinds of line never count, because LLVM reports them as "not run" without any code on them
having been skipped:
- lines holding only closing brackets (`}`, `)`, `]`), such as the brace after a `fatalError`
  or after a loop that only exits by returning;
- comment lines directly above a `coverage:ignore` line, which explain it.

usage: coverage_gate.py <report.lcov> [--repo <path>] [--summary <file>]

Writes a Markdown summary to --summary, or to $GITHUB_STEP_SUMMARY in GitHub Actions.
Uses only the standard library.
"""
import argparse
import os
import pathlib
import re
import sys

SOURCE_PREFIX = "Sources/AsyncSwiftyNetworking/"
IGNORE_MARKER = "coverage:ignore"
CLOSING_ONLY = re.compile(r"^\s*[})\]][})\],;\s]*$")
COMMENT_ONLY = re.compile(r"^\s*//")


def read_exclusions(path):
    """File paths (relative to SOURCE_PREFIX) and their reasons."""
    exclusions = {}
    for number, raw in enumerate(path.read_text().splitlines(), 1):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        name, _, reason = line.partition("#")
        name, reason = name.strip(), reason.strip()
        if not reason:
            sys.exit(f"{path}:{number}: '{name}' has no reason. Add one after '#'.")
        exclusions[name] = reason
    return exclusions


def read_lcov(path):
    """{source path: {line number: hit count}} for every file in the report."""
    files, current = {}, None
    for raw in path.read_text().splitlines():
        if raw.startswith("SF:"):
            current = files.setdefault(raw[3:], {})
        elif raw.startswith("DA:") and current is not None:
            line, count = raw[3:].split(",")[:2]
            number = int(line)
            # A line can appear more than once (generic specialisations): it ran if any did.
            current[number] = max(current.get(number, 0), int(count))
        elif raw == "end_of_record":
            current = None
    return files


def relative_name(source_path):
    index = source_path.find(SOURCE_PREFIX)
    return None if index < 0 else source_path[index + len(SOURCE_PREFIX):]


def ignored_lines(source_file):
    """Line numbers that don't count: marked lines and the comments explaining them, and
    closing-bracket-only lines."""
    if not source_file.exists():
        return set()
    lines = source_file.read_text().splitlines()
    ignored = set()
    for number, text in enumerate(lines, 1):
        if CLOSING_ONLY.match(text):
            ignored.add(number)
        if IGNORE_MARKER in text:
            ignored.add(number)
            above = number - 1
            while above >= 1 and COMMENT_ONLY.match(lines[above - 1]):
                ignored.add(above)
                above -= 1
    return ignored


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("lcov", type=pathlib.Path)
    parser.add_argument("--repo", type=pathlib.Path, default=pathlib.Path("."))
    parser.add_argument("--summary", type=pathlib.Path, default=os.environ.get("GITHUB_STEP_SUMMARY"))
    args = parser.parse_args()

    coverage_dir = args.repo / ".github" / "coverage"
    exclusions = read_exclusions(coverage_dir / "exclusions.txt")
    minimum = float((coverage_dir / "minimum.txt").read_text().strip())

    rows, seen = [], set()
    total_lines = total_hit = 0
    for source_path, lines in sorted(read_lcov(args.lcov).items()):
        name = relative_name(source_path)
        if name is None:
            continue  # tests, dependencies
        seen.add(name)
        if name in exclusions:
            continue
        ignored = ignored_lines(args.repo / SOURCE_PREFIX / name)
        counted = {number: hits for number, hits in lines.items() if number not in ignored}
        hit = sum(1 for hits in counted.values() if hits > 0)
        missed = sorted(number for number, hits in counted.items() if hits == 0)
        total_lines += len(counted)
        total_hit += hit
        if missed:
            rows.append((name, len(counted), hit, missed))

    # An exclusion for a file the report doesn't have is out of date (moved, deleted or renamed),
    # or the file isn't built on this platform. Worth a look, not a failure.
    stale = sorted(set(exclusions) - seen)

    percent = 100.0 * total_hit / total_lines if total_lines else 100.0
    passed = percent + 1e-9 >= minimum

    out = [
        "## Coverage",
        "",
        f"**{percent:.2f}%** of {total_lines} lines in scope ({total_hit} run). "
        f"Minimum: {minimum:.2f}%. {'Passed.' if passed else '**Failed.**'}",
        "",
        f"{len(exclusions)} files excluded (see `.github/coverage/exclusions.txt`); "
        f"lines marked `{IGNORE_MARKER}` in the source don't count.",
    ]
    if stale:
        out += ["", "Excluded but not in this report: " + ", ".join(f"`{name}`" for name in stale) + "."]
    if rows:
        out += ["", "| File | Lines | Run | Not run |", "|---|---:|---:|---|"]
        for name, count, hit, missed in sorted(rows, key=lambda row: row[2] / row[1]):
            shown = ", ".join(map(str, missed[:12])) + (" …" if len(missed) > 12 else "")
            out.append(f"| `{name}` | {count} | {hit} | {shown} |")
    if passed and percent >= minimum + 0.5:
        out += ["", f"Coverage is above the minimum: raise `.github/coverage/minimum.txt` to {percent:.2f}."]
    report = "\n".join(out) + "\n"

    print(report)
    if args.summary:
        with open(args.summary, "a") as summary:
            summary.write(report)
    if not passed:
        print(f"::error::Coverage {percent:.2f}% is below the minimum {minimum:.2f}%.")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
