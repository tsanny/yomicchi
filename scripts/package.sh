#!/bin/sh
# Builds the universal app and writes the release assets to dist/: Yomicchi-<version>.dmg and .zip, a .sha256 for each,
# and the PyPI wheel. With APPLE_ID, APPLE_APP_PASSWORD and APPLE_TEAM_ID set, Apple notarizes the app and then the
# disk image, and the tickets are stapled to both. The zip and the wheel hold the stapled app.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
"$root/scripts/build-app.sh" --universal
app="$root/dist/Yomicchi.app"
# Each slice must start (x86_64 runs under Rosetta).
for arch in $(lipo -archs "$app/Contents/MacOS/Yomicchi"); do arch -"$arch" "$app/Contents/MacOS/Yomicchi" --selftest; done
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Sends a zip or disk image to Apple and waits. Stops the build with Apple's log unless it is Accepted.
notarize() {
    result=$(xcrun notarytool submit "$1" --apple-id "$APPLE_ID" --password "$APPLE_APP_PASSWORD" --team-id "$APPLE_TEAM_ID" --wait --output-format json)
    status=$(printf %s "$result" | plutil -extract status raw -)
    echo "notarization of $(basename "$1"): $status"
    if [ "$status" != Accepted ]; then
        xcrun notarytool log "$(printf %s "$result" | plutil -extract id raw -)" --apple-id "$APPLE_ID" --password "$APPLE_APP_PASSWORD" --team-id "$APPLE_TEAM_ID"
        exit 1
    fi
}

notary=
if [ -n "${APPLE_APP_PASSWORD:-}" ]; then
    notary=yes
    ditto -c -k --keepParent "$app" "$tmp/Yomicchi.zip"
    notarize "$tmp/Yomicchi.zip"
    xcrun stapler staple "$app"
else
    echo "no APPLE_APP_PASSWORD, so this build is not notarized"
fi

zip="$root/dist/Yomicchi-$version.zip"
rm -f "$zip"
ditto -c -k --keepParent "$app" "$zip"

# The disk image opens a window with the app and a link to Applications, to drag it across.
# ponytail: no background picture or icon positions, which need Finder scripting; add them if people miss the arrow.
dmg="$root/dist/Yomicchi-$version.dmg"
mkdir "$tmp/dmg"
ditto "$app" "$tmp/dmg/Yomicchi.app"
ln -s /Applications "$tmp/dmg/Applications"
rm -f "$dmg"
# hdiutil sometimes fails with "Resource busy" on CI machines, so it gets three tries.
for try in 1 2 3; do
    hdiutil create -volname Yomicchi -srcfolder "$tmp/dmg" -format UDZO "$dmg" && break
    sleep 5
done
[ -f "$dmg" ]
if [ -n "${SIGNING:-}" ]; then
    codesign --force --timestamp --sign "${SIGNING%% *}" --keychain "${SIGNING#* }" "$dmg"
fi
if [ -n "$notary" ]; then
    notarize "$dmg"
    xcrun stapler staple "$dmg"
fi

for f in "$zip" "$dmg"; do
    (cd "$root/dist" && shasum -a 256 "$(basename "$f")" > "$(basename "$f").sha256" && cat "$(basename "$f").sha256")
done
python3 "$root/scripts/build-wheel.py" "$app" "$root/dist"
