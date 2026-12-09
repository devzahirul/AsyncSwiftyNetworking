#!/usr/bin/env python3
"""Release gate (#75): is the new version number right for the API changes since the last release?

- Anything broken (removed or changed incompatibly) needs a new major version.
- Anything added needs at least a new minor version.
- Otherwise a patch version is enough.

usage:
  release_gate.py --version 2.2.0 --previous 2.1.0 --breaks breaks.txt \\
                  --old-symbols old.txt --new-symbols new.txt [--enforce] [--summary out.md]
                  [--outputs file]

--breaks is the output of `swift package diagnose-api-breaking-changes <previous>`.
--old-symbols / --new-symbols are `public_symbols.py` listings of the two versions.
Without --enforce (a dry run) it only reports. --outputs appends `breaks=`, `added=`, `required=`
and `passed=` lines to a file, such as $GITHUB_OUTPUT. Standard library only.
"""
import argparse
import re
import sys

VERSION = re.compile(r"^v?(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?$")
BUMPS = ["patch", "minor", "major"]


def parse_version(text):
    match = VERSION.match(text.strip())
    if not match:
        raise ValueError(f"'{text}' isn't a semantic version like 1.2.3")
    major, minor, patch, prerelease = match.groups()
    return (int(major), int(minor), int(patch)), prerelease


def bump_kind(previous, new):
    """'major', 'minor' or 'patch' for the step from previous to new, or None if new isn't
    greater. Pre-release suffixes are ignored: 3.0.0-beta.1 after 2.1.0 is a major step."""
    (old, _), (current, _) = parse_version(previous), parse_version(new)
    if current <= old:
        return None
    if current[0] > old[0]:
        return "major"
    if current[1] > old[1]:
        return "minor"
    return "patch"


def read_breaks(text):
    """The breaks `diagnose-api-breaking-changes` reported, without the emoji."""
    breaks = []
    for line in text.splitlines():
        index = line.find("API breakage:")
        if index >= 0:
            breaks.append(line[index:].strip())
    return breaks


def read_symbols(text):
    """{identifier: name} from a public_symbols.py listing (identifier, tab, name)."""
    symbols = {}
    for line in text.splitlines():
        if "\t" in line:
            identifier, name = line.split("\t", 1)
            symbols[identifier] = name
    return symbols


def evaluate(version, previous, breaks, old_symbols, new_symbols):
    """The decision, as a dict: required and actual bump, whether it passes, and the details."""
    added = sorted(new_symbols[key] for key in set(new_symbols) - set(old_symbols))
    required = "major" if breaks else "minor" if added else "patch"
    actual = bump_kind(previous, version)
    passed = actual is not None and BUMPS.index(actual) >= BUMPS.index(required)
    return {
        "version": version, "previous": previous, "breaks": breaks, "added": added,
        "required": required, "actual": actual, "passed": passed,
    }


def summary(result):
    lines = [
        f"## Release {result['version']}: API changes since {result['previous']}",
        "",
        f"- **Breaking changes:** {len(result['breaks'])}",
        f"- **New public symbols:** {len(result['added'])}",
        f"- **Required version step:** {result['required']}; "
        + (f"**{result['version']}** is a {result['actual']} step." if result["actual"]
           else f"**{result['version']}** isn't greater than {result['previous']}."),
        "",
        "**Passed.**" if result["passed"] else "**Failed:** the version number doesn't match the changes.",
    ]
    if result["breaks"]:
        lines += ["", "### Breaking changes", "```"] + result["breaks"] + ["```"]
    if result["added"]:
        shown = result["added"][:50]
        lines += ["", "### New public symbols", "```"] + shown + ["```"]
        if len(result["added"]) > len(shown):
            lines.append(f"…and {len(result['added']) - len(shown)} more.")
    return "\n".join(lines) + "\n"


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--version", required=True)
    parser.add_argument("--previous", required=True)
    parser.add_argument("--breaks", required=True)
    parser.add_argument("--old-symbols", required=True)
    parser.add_argument("--new-symbols", required=True)
    parser.add_argument("--enforce", action="store_true")
    parser.add_argument("--summary")
    parser.add_argument("--outputs")
    args = parser.parse_args(argv)

    result = evaluate(
        args.version, args.previous,
        read_breaks(open(args.breaks).read()),
        read_symbols(open(args.old_symbols).read()),
        read_symbols(open(args.new_symbols).read()),
    )
    report = summary(result)
    print(report)
    if args.summary:
        with open(args.summary, "a") as out:
            out.write(report)
    if args.outputs:
        with open(args.outputs, "a") as out:
            out.write(f"breaks={len(result['breaks'])}\nadded={len(result['added'])}\n"
                      f"required={result['required']}\npassed={str(result['passed']).lower()}\n")
    if not result["passed"]:
        message = (f"Releasing {args.version} after {args.previous} is a {result['actual'] or 'non-increasing'} step, "
                   f"but the API changes need a {result['required']} release.")
        if args.enforce:
            print(f"::error::{message}")
            return 1
        print(f"::warning::{message} (dry run: not enforced)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
