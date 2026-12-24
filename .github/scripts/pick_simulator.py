#!/usr/bin/env python3
"""Picks the iPhone simulator to test on, and prints its UDID.

Runner images hold simulators for several iOS versions, but xcodebuild refuses to test at all when
the simulator matching its SDK isn't installed. So this picks that version, or fails and says so.

usage: xcrun simctl list devices available --json | pick_simulator.py <SDK version>
"""
import json
import re
import sys


def version(text):
    return tuple(int(part) for part in text.split("."))


def pick(devices, sdk):
    """(iOS version, device) for `simctl list devices --json`'s "devices", or None."""
    phones = []
    for runtime, entries in devices.items():
        match = re.search(r"\.iOS-(\d+(?:-\d+)*)$", runtime)
        for device in entries if match else []:
            if device["name"].startswith("iPhone"):
                phones.append((version(match.group(1).replace("-", ".")), device))
    return next(((ios, device) for ios, device in phones if ios == sdk), None)


def main():
    found = pick(json.load(sys.stdin)["devices"], version(sys.argv[1]))
    if found is None:
        sys.exit(f"No iPhone simulator for iOS {sys.argv[1]}, which this Xcode needs. Use an Xcode whose simulator is on the image.")
    ios, device = found
    print(f"Using {device['name']} (iOS {'.'.join(map(str, ios))}) with SDK {sys.argv[1]}", file=sys.stderr)
    print(device["udid"])


if __name__ == "__main__":
    main()
