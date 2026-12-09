#!/usr/bin/env python3
"""CHANGELOG check for a release (#75).

Releasing X.Y.Z (after the previous release P) requires CHANGELOG.md to have:
- a `## [X.Y.Z] - YYYY-MM-DD` section with a valid date and at least one entry;
- an empty `## [Unreleased]` section (its entries moved to the new version);
- compare links `[Unreleased]: .../compare/X.Y.Z...HEAD` and `[X.Y.Z]: .../compare/P...X.Y.Z`.

A pre-release (X.Y.Z-beta.1) without its own section passes: it uses generated notes.

usage: changelog_check.py <version> <previous version> [CHANGELOG.md]
Standard library only.
"""
import datetime
import re
import sys


def sections(text):
    """{heading name: (heading line, body)} for every `## [name]` section."""
    found = {}
    matches = list(re.finditer(r"^## \[([^\]]+)\](.*)$", text, flags=re.M))
    for index, match in enumerate(matches):
        end = matches[index + 1].start() if index + 1 < len(matches) else len(text)
        body = text[match.end():end]
        # The link references at the end of the file aren't part of the last section.
        body = re.split(r"^\[[^\]]+\]: ", body, maxsplit=1, flags=re.M)[0]
        found[match.group(1)] = (match.group(0), body)
    return found


def has_entries(body):
    return any(line.lstrip().startswith(("- ", "* ")) for line in body.splitlines())


def check(text, version, previous):
    """A list of problems; empty when the CHANGELOG is ready for the release."""
    problems = []
    found = sections(text)
    is_prerelease = "-" in version

    if version in found:
        heading, body = found[version]
        date = re.match(r"^## \[[^\]]+\] - (\d{4}-\d{2}-\d{2})\s*$", heading)
        if not date:
            problems.append(f"The heading for {version} needs a date: `## [{version}] - YYYY-MM-DD`.")
        else:
            try:
                datetime.date.fromisoformat(date.group(1))
            except ValueError:
                problems.append(f"The date in the heading for {version} isn't a valid date: {date.group(1)}.")
        if not has_entries(body):
            problems.append(f"The section for {version} has no entries.")
    elif not is_prerelease:
        problems.append(f"CHANGELOG.md has no section for {version}. Add `## [{version}] - YYYY-MM-DD`.")

    if "Unreleased" in found and has_entries(found["Unreleased"][1]) and not is_prerelease:
        problems.append(f"The Unreleased section still has entries. Move them to the {version} section.")

    if version in found:
        base = r"https://github\.com/[^/\s]+/[^/\s]+/compare/"
        if not re.search(rf"^\[Unreleased\]: {base}{re.escape(version)}\.\.\.HEAD\s*$", text, flags=re.M):
            problems.append(f"The [Unreleased] link should compare {version}...HEAD.")
        if not re.search(rf"^\[{re.escape(version)}\]: {base}{re.escape(previous)}\.\.\.{re.escape(version)}\s*$",
                         text, flags=re.M):
            problems.append(f"Add a link: [{version}]: …/compare/{previous}...{version}.")
    return problems


def main(argv=None):
    argv = sys.argv[1:] if argv is None else argv
    if len(argv) not in (2, 3):
        sys.exit("usage: changelog_check.py <version> <previous version> [CHANGELOG.md]")
    version, previous = argv[0], argv[1]
    path = argv[2] if len(argv) == 3 else "CHANGELOG.md"
    problems = check(open(path).read(), version, previous)
    for problem in problems:
        print(f"::error::{problem}")
    if not problems:
        print(f"CHANGELOG.md is ready for {version}.")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
