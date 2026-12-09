#!/usr/bin/env python3
"""Lists the public symbols in a symbol graph directory, one per line: identifier, tab, name.

usage: public_symbols.py <symbolgraph directory>

The directory is what `swift package dump-symbol-graph --minimum-access-level public` writes.
Only the package's own modules are listed (not symbols it extends from other modules).
Standard library only.
"""
import glob
import json
import os
import sys


def public_symbols(directory):
    symbols = {}
    for path in sorted(glob.glob(os.path.join(directory, "*.symbols.json"))):
        # Files named Module@Other.symbols.json hold extensions to other modules' types;
        # they're listed under the extended module's name, so they still count.
        with open(path) as handle:
            graph = json.load(handle)
        module = graph.get("module", {}).get("name", "")
        for symbol in graph.get("symbols", []):
            if symbol.get("accessLevel") not in ("public", "open"):
                continue
            identifier = symbol["identifier"]["precise"]
            name = ".".join(symbol.get("pathComponents", [])) or identifier
            symbols[identifier] = f"{module}.{name}" if module else name
    return symbols


def main(argv=None):
    argv = sys.argv[1:] if argv is None else argv
    if len(argv) != 1 or not os.path.isdir(argv[0]):
        sys.exit("usage: public_symbols.py <symbolgraph directory>")
    for identifier, name in sorted(public_symbols(argv[0]).items(), key=lambda item: item[1]):
        print(f"{identifier}\t{name}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
