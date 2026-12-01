#!/bin/sh
# Rebuild assets/: icon SVGs, AppIcon.icns, logo.png and social-preview.png.
# Needs node and swiftc (Command Line Tools).
set -eu
S=$(cd "$(dirname "$0")" && pwd)
A=$(dirname "$S")
T=${TMPDIR:-/tmp}/yomicchi-brand
I=$T/AppIcon.iconset
rm -rf "$I" && mkdir -p "$I"
swiftc -O "$S/render.swift" -o "$T/render"
node "$S/gen.mjs" "$A"

# macOS 26 puts any 16 or 32 px 1x image in a gray container, so those two
# slots stay empty and macOS scales a larger one. 16 pt @2x gets the small drawing.
r() { "$T/render" "$A/$1" "$I/$2" "$3" "$3"; }
r icon-small.svg icon_16x16@2x.png 32
r icon.svg icon_32x32@2x.png 64
for s in 128 256 512; do
  r icon.svg "icon_${s}x${s}.png" $s
  r icon.svg "icon_${s}x${s}@2x.png" $((s * 2))
done
iconutil -c icns "$I" -o "$A/AppIcon.icns"

"$T/render" "$S/logo.html" "$A/logo.png" 512 160
"$T/render" "$S/social.html" "$A/social-preview.png" 1280 640
