#!/usr/bin/env python3
"""Compares Yomiscan's Anki markers with Yomitan's own renderer for one sentence.

Usage: tools/anki-parity.py <yomitan-checkout> <sentence> <offset> [--title T] [--compact]
Needs `swift build` (for .build/debug/yomi) and the one-time setup in tools/yomitan-anki-oracle.mjs.
Prints each marker as `same` or as both values. Exits 1 when any marker differs.
"""
import json
import pathlib
import subprocess
import sys
import tempfile

root = pathlib.Path(__file__).resolve().parent.parent
args = sys.argv[1:]
flags = [a for a in args if a == "--compact"]
rest = [a for a in args if a != "--compact"]
title = ""
if "--title" in rest:
    i = rest.index("--title")
    title = rest[i + 1]
    del rest[i:i + 2]
if len(rest) != 3:
    sys.exit(__doc__)
yomitan, sentence, offset = rest

with tempfile.TemporaryDirectory() as tmp:
    oracle_input = pathlib.Path(tmp, "input.json")
    ours = json.loads(subprocess.run(
        [str(root / ".build/debug/yomi"), "anki-render", sentence, "--offset", offset, "--title", title,
         "--oracle-input", str(oracle_input), *flags],
        check=True, capture_output=True, text=True).stdout)
    theirs = json.loads(subprocess.run(
        ["node", str(root / "tools/yomitan-anki-oracle.mjs"), yomitan],
        stdin=oracle_input.open(), check=True, capture_output=True, text=True).stdout)

if theirs["errors"]:
    print("oracle errors:", theirs["errors"])
differ = 0
for marker in sorted(ours):
    a, b = ours[marker], theirs["fields"].get(marker)
    if a == b:
        print(f"same  {{{marker}}} = {a}")
    else:
        differ += 1
        print(f"DIFF  {{{marker}}}\n  yomiscan: {a}\n  yomitan:  {b}")
print(f"{len(ours) - differ}/{len(ours)} markers identical")
sys.exit(1 if differ else 0)
