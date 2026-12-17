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
mocks=$!
"$root/tools/mock-ankiconnect.py" 8769 --log "$tmp/ignoring.jsonl" --ignore updateNoteFields &
mocks="$mocks $!"
trap 'kill $mocks; wait $mocks 2>/dev/null || :; rm -rf "$tmp"' EXIT
sleep 1
"$bin/yomi" anki-defaults --server http://127.0.0.1:8768 --deck Default --model Basic > "$tmp/anki.json"
CFFIXED_USER_HOME="$tmp/home" "$bin/Yomicchi" --ocr "$root/Tests/taberu.png" 52 60 --lookup --anki-add --anki-view \
    --anki-settings "$tmp/anki.json" | tee "$tmp/anki.txt"
grep -q '^anki: added note' "$tmp/anki.txt"
grep -q '^anki: opened' "$tmp/anki.txt"
# Yomitan's default duplicate behavior: ✓ with ＋, and ＋ adds a second note.
anki_again() {
    CFFIXED_USER_HOME="$tmp/home" "$bin/Yomicchi" --ocr "$root/Tests/taberu.png" 52 60 --lookup --anki-add \
        --anki-settings "$1" | tee "$tmp/again.txt"
}
anki_again "$tmp/anki.json"
grep -q '^anki buttons before: ✓＋' "$tmp/again.txt"
grep -q '^anki: added note' "$tmp/again.txt"
sed 's/"duplicateBehavior" *: *"new"/"duplicateBehavior":"prevent"/' "$tmp/anki.json" > "$tmp/prevent.json"
anki_again "$tmp/prevent.json"
grep -q '^anki buttons before: ✓$' "$tmp/again.txt"
grep -q '^anki: add failed: .*duplicate' "$tmp/again.txt"
# "Allow overwriting": ✓ with ↻, and ↻ updates the note in place.
# Front appends, so the update must carry the old and the new value, sent to the first note.
python3 - "$tmp/anki.json" "$tmp/overwrite.json" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
s["duplicateBehavior"] = "overwrite"
next(f for f in s["fields"] if f["name"] == "Front")["overwrite"] = "append"
json.dump(s, open(sys.argv[2], "w"))
PY
anki_again "$tmp/overwrite.json"
grep -q '^anki buttons before: ✓↻$' "$tmp/again.txt"
grep -q '^anki: overwrote note' "$tmp/again.txt"
python3 - "$tmp/mock.jsonl" "$(sed -n 's/^anki: added note \([0-9]*\).*/\1/p' "$tmp/anki.txt")" <<'PY'
import json, sys
log = [json.loads(line) for line in open(sys.argv[1])]
note = [e for e in log if e.get("action") == "updateNoteFields"][-1]["params"]["note"]
front = note["fields"]["Front"]
assert note["id"] == int(sys.argv[2]), f"updated note {note['id']}, not the first one {sys.argv[2]}"
assert front and front[:len(front) // 2] * 2 == front, f"Front {front!r} is not the old value followed by the new one"
PY
# The camera adds its image to the {screenshot} field only.
python3 - "$tmp/prevent.json" "$tmp/screenshot.json" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
next(f for f in s["fields"] if f["name"] == "Back")["template"] = "{screenshot}"
json.dump(s, open(sys.argv[2], "w"))
PY
CFFIXED_USER_HOME="$tmp/home" "$bin/Yomicchi" --ocr "$root/Tests/taberu.png" 52 60 --lookup --anki-add \
    --anki-screenshot --anki-settings "$tmp/screenshot.json" | tee "$tmp/screenshot.txt"
grep -q '^anki: added a screenshot' "$tmp/screenshot.txt"
python3 - "$tmp/mock.jsonl" <<'PY'
import json, sys
log = [json.loads(line) for line in open(sys.argv[1])]
fields = [e for e in log if e.get("action") == "updateNoteFields"][-1]["params"]["note"]["fields"]
assert list(fields) == ["Back"] and '<img src="yomicchi_screenshot_' in fields["Back"], fields
PY
# An update that Anki ignores is a failure. The first run adds the note and the second one updates it.
sed 's/:8768/:8769/' "$tmp/overwrite.json" > "$tmp/ignoring.json"
anki_again "$tmp/ignoring.json"
anki_again "$tmp/ignoring.json"
grep -q '^anki: add failed: Anki did not save the change' "$tmp/again.txt"
# The answers came from this mock, not from another server on the port.
grep -q '"action": "guiBrowse"' "$tmp/mock.jsonl"

"$root/scripts/build-app.sh"
codesign -dv -r- "$root/dist/Yomicchi.app"
