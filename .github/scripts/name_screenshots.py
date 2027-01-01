#!/usr/bin/env python3
"""Copies the screenshots UI tests attached, as <name>.png.

`xcresulttool export attachments` gives files random names, and lists the attachments' own names,
such as "movies_0_<UUID>.png", in manifest.json. Attachments Xcode adds itself are left out.

usage: name_screenshots.py <exported folder> <output folder>
"""
import json
import pathlib
import re
import shutil
import sys


def collect(exported, output):
    output.mkdir(parents=True, exist_ok=True)
    for test in json.loads((exported / "manifest.json").read_text()):
        for attachment in test["attachments"]:
            match = re.match(r"([a-z-]+)_\d+_[0-9A-Fa-f-]+\.png$", attachment["suggestedHumanReadableName"])
            if match:
                shutil.copy(exported / attachment["exportedFileName"], output / f"{match.group(1)}.png")


if __name__ == "__main__":
    collect(pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]))
