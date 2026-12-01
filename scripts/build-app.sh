#!/bin/sh
# Builds dist/Yomicchi.app: a release binary, Info.plist, and an ad-hoc signature.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
swift build -c release --product Yomicchi --package-path "$root"
bin=$(swift build -c release --product Yomicchi --package-path "$root" --show-bin-path)/Yomicchi

app="$root/dist/Yomicchi.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$bin" "$app/Contents/MacOS/Yomicchi"
cat > "$app/Contents/Info.plist" <<'EOF'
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
	<string>0.1</string>
	<key>LSUIElement</key>
	<true/>
	<key>LSMinimumSystemVersion</key>
	<string>15.0</string>
	<key>NSScreenCaptureUsageDescription</key>
	<string>Yomicchi reads the text under the cursor to look it up.</string>
</dict>
</plist>
EOF
plutil -lint "$app/Contents/Info.plist" >/dev/null
if signing=$("$root/scripts/dev-signing.sh" --existing 2>/dev/null); then
    codesign --force --sign "${signing%% *}" --keychain "${signing#* }" "$app"
else
    echo "note: ad-hoc signature, so macOS asks for Screen Recording again after this build." >&2
    echo "      Run scripts/dev-signing.sh once to keep the grant across builds." >&2
    codesign --force --sign - "$app"
fi
echo "$app"
