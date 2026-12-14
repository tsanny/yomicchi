#!/bin/sh
# What CI runs: build, both selftests, ＋ and ✓ against a slow mock Anki, and the app bundle.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
swift --version
swift build --package-path "$root"
bin=$(swift build --package-path "$root" --show-bin-path)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
"$bin/yomi" selftest --db "$tmp/ci.db"
"$bin/Yomicchi" --selftest
"$bin/Yomicchi" --page-selftest

# ＋ then ✓ on an image of 食べる, with a one-word dictionary in a home folder of its own.
# The mock answers addNote and guiBrowse after 2 s, as a real Anki can.
python3 - "$tmp/dict.zip" <<'EOF'
import json, sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("index.json", json.dumps({"title": "CI", "format": 3, "revision": "1"}))
    z.writestr("term_bank_1.json", json.dumps([["食べる", "たべる", "v1", "v1", 0, ["to eat"], 1, ""]], ensure_ascii=False))
EOF
"$bin/yomi" import "$tmp/dict.zip" --db "$tmp/home/Library/Application Support/Yomicchi/dictionaries.sqlite"
"$root/tools/mock-ankiconnect.py" 8768 --log "$tmp/mock.jsonl" --delay addNote=2 --delay guiBrowse=2 &
mock=$!
trap 'kill $mock; wait $mock 2>/dev/null || :; rm -rf "$tmp"' EXIT
sleep 1
"$bin/yomi" anki-defaults --server http://127.0.0.1:8768 --deck Default --model Basic > "$tmp/anki.json"
CFFIXED_USER_HOME="$tmp/home" "$bin/Yomicchi" --ocr "$root/Tests/taberu.png" 52 60 --lookup --anki-add --anki-view \
    --anki-settings "$tmp/anki.json" | tee "$tmp/anki.txt"
grep -q '^anki: added note' "$tmp/anki.txt"
grep -q '^anki: opened' "$tmp/anki.txt"
# The answers came from this mock, not from another server on the port.
grep -q '"action": "guiBrowse"' "$tmp/mock.jsonl"

"$root/scripts/build-app.sh"
codesign -dv -r- "$root/dist/Yomicchi.app"
