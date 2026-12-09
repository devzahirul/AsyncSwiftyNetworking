#!/usr/bin/env python3
"""Prints the release a new version is compared with (#75): the highest stable release tag
below it. Tags may have a `v` prefix (older releases do); pre-release tags are skipped.

usage: git tag | previous_release.py <new version>
Exits 1 if there's no earlier release. Standard library only.
"""
import sys

from release_gate import parse_version


def previous_release(version, tags):
    target, _ = parse_version(version)
    candidates = []
    for tag in tags:
        try:
            core, prerelease = parse_version(tag)
        except ValueError:
            continue
        if prerelease is None and core < target:
            candidates.append((core, tag.strip()))
    return max(candidates)[1] if candidates else None


def main(argv=None):
    argv = sys.argv[1:] if argv is None else argv
    if len(argv) != 1:
        sys.exit("usage: git tag | previous_release.py <new version>")
    previous = previous_release(argv[0], sys.stdin.read().split())
    if previous is None:
        print(f"No release before {argv[0]}.", file=sys.stderr)
        return 1
    print(previous)
    return 0


if __name__ == "__main__":
    sys.exit(main())
