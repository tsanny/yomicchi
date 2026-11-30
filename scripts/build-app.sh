#!/bin/sh
# Builds dist/Yomiscan.app: a release binary, Info.plist, and an ad-hoc signature.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
swift build -c release --product Yomiscan --package-path "$root"
bin=$(swift build -c release --product Yomiscan --package-path "$root" --show-bin-path)/Yomiscan

app="$root/dist/Yomiscan.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$bin" "$app/Contents/MacOS/Yomiscan"
cat > "$app/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleIdentifier</key>
	<string>dev.yomiscan.app</string>
	<key>CFBundleName</key>
	<string>Yomiscan</string>
	<key>CFBundleExecutable</key>
	<string>Yomiscan</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>0.1</string>
	<key>LSUIElement</key>
	<true/>
	<key>LSMinimumSystemVersion</key>
	<string>15.0</string>
	<key>NSScreenCaptureUsageDescription</key>
	<string>Yomiscan reads the text under the cursor to look it up.</string>
</dict>
</plist>
EOF
plutil -lint "$app/Contents/Info.plist" >/dev/null
codesign --force --sign - "$app"
echo "$app"
