#!/bin/sh
# Builds dist/Yomicchi.app: a release binary, Info.plist, and a signature.
# The version is the latest v* tag without the v (v0.1.0 gives 0.1.0, later commits add -<n>-g<hash>).
# The build number is the commit count, so it only goes up.
# Usage: scripts/build-app.sh [--universal]   (--universal: one binary for arm64 and x86_64)
# SIGNING="<identity> <keychain>" signs with that identity instead of the one from dev-signing.sh.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
version=$(git -C "$root" describe --tags --match 'v[0-9]*' 2>/dev/null || echo v0.0.0-dev)
version=${version#v}
build=$(git -C "$root" rev-list --count HEAD 2>/dev/null || echo 0)
archs=$(uname -m)
[ "${1:-}" = "--universal" ] && archs="arm64 x86_64"

bins=
for arch in $archs; do
    swift build -c release --product Yomicchi --package-path "$root" --arch "$arch"
    bins="$bins $(swift build -c release --product Yomicchi --package-path "$root" --arch "$arch" --show-bin-path)/Yomicchi"
done

app="$root/dist/Yomicchi.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
lipo -create $bins -output "$app/Contents/MacOS/Yomicchi"
cp "$root/LICENSE" "$root/NOTICE" "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleIdentifier</key>
	<string>dev.yomicchi.app</string>
	<key>CFBundleName</key>
	<string>Yomicchi</string>
	<key>CFBundleExecutable</key>
	<string>Yomicchi</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>$version</string>
	<key>CFBundleVersion</key>
	<string>$build</string>
	<key>NSHumanReadableCopyright</key>
	<string>Copyright © 2026 Yomicchi Authors. Free software under GPL-3.0-or-later, with no warranty.</string>
	<key>LSUIElement</key>
	<true/>
	<key>LSMinimumSystemVersion</key>
	<string>15.0</string>
	<key>NSScreenCaptureUsageDescription</key>
	<string>Yomicchi reads the text under the cursor to look it up.</string>
</dict>
</plist>
EOF
if [ -f "$root/assets/AppIcon.icns" ]; then
    cp "$root/assets/AppIcon.icns" "$app/Contents/Resources/"
    plutil -insert CFBundleIconFile -string AppIcon "$app/Contents/Info.plist"
fi
plutil -lint "$app/Contents/Info.plist" >/dev/null
# Every build uses the hardened runtime, which notarization requires. Release builds (SIGNING set) also get a secure timestamp.
if signing=${SIGNING:-$("$root/scripts/dev-signing.sh" --existing 2>/dev/null)}; then
    timestamp=--timestamp=none
    [ -n "${SIGNING:-}" ] && timestamp=--timestamp
    codesign --force --options runtime "$timestamp" --sign "${signing%% *}" --keychain "${signing#* }" "$app"
else
    echo "note: ad-hoc signature, so macOS asks for Screen Recording again after this build." >&2
    echo "      Run scripts/dev-signing.sh once to keep the grant across builds." >&2
    codesign --force --options runtime --sign - "$app"
fi
echo "$app"
