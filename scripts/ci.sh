#!/bin/sh
# What CI runs: build, both selftests, and the app bundle.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
swift --version
swift build --package-path "$root"
bin=$(swift build --package-path "$root" --show-bin-path)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
"$bin/yomi" selftest --db "$tmp/ci.db"
"$bin/Yomicchi" --selftest
"$root/scripts/build-app.sh"
codesign -dv -r- "$root/dist/Yomicchi.app"
