#!/bin/sh
# Builds the universal app and writes the release assets: dist/Yomicchi-<version>.zip, its .sha256, and the PyPI wheel.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
"$root/scripts/build-app.sh" --universal
app="$root/dist/Yomicchi.app"
# Each slice must start (x86_64 runs under Rosetta).
for arch in $(lipo -archs "$app/Contents/MacOS/Yomicchi"); do arch -"$arch" "$app/Contents/MacOS/Yomicchi" --selftest; done
name="Yomicchi-$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist").zip"
rm -f "$root/dist/$name"
ditto -c -k --keepParent "$app" "$root/dist/$name"
(cd "$root/dist" && shasum -a 256 "$name" > "$name.sha256")
cat "$root/dist/$name.sha256"
python3 "$root/scripts/build-wheel.py" "$app" "$root/dist"
