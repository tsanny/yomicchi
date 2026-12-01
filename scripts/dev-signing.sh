#!/bin/sh
# Signs local builds with one self-signed certificate, so a rebuilt Yomicchi.app keeps its Screen Recording grant.
# macOS ties the grant of an ad-hoc signed app to that exact binary, and forgets it after every build.
# The first run makes the certificate in its own keychain and asks macOS to trust it for code signing (a password dialog).
# Prints "<certificate SHA-1> <keychain path>" for build-app.sh.
# Usage: scripts/dev-signing.sh [--existing]   (--existing: exit 1 instead of making a certificate)
set -eu
name="Yomicchi Local Signing"
dir="$HOME/.config/yomicchi"
kc="$dir/signing.keychain-db"
pwfile="$dir/signing-password"

if [ ! -f "$kc" ]; then
    [ "${1:-}" = "--existing" ] && exit 1
    mkdir -p "$dir"
    (umask 077; openssl rand -hex 24 > "$pwfile")
    pw=$(cat "$pwfile")
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj "/CN=$name" \
        -addext "keyUsage=critical,digitalSignature" -addext "extendedKeyUsage=critical,codeSigning" \
        -keyout "$tmp/key.pem" -out "$tmp/cert.pem" 2>/dev/null
    openssl pkcs12 -export -inkey "$tmp/key.pem" -in "$tmp/cert.pem" -out "$tmp/id.p12" -passout pass:"$pw"
    security create-keychain -p "$pw" "$kc"
    security set-keychain-settings "$kc"
    security unlock-keychain -p "$pw" "$kc"
    security import "$tmp/id.p12" -k "$kc" -f pkcs12 -P "$pw" -T /usr/bin/codesign >/dev/null
    security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$pw" "$kc" >/dev/null
    security add-trusted-cert -r trustRoot -p codeSign -k "$kc" "$tmp/cert.pem"
fi

security unlock-keychain -p "$(cat "$pwfile")" "$kc"
# codesign finds the identity only in a keychain on the search list.
security list-keychains -d user | grep -qF "$kc" || security list-keychains -d user | xargs security list-keychains -d user -s "$kc"
id=$(security find-identity -v -p codesigning "$kc" | awk -v n="\"$name\"" 'index($0, n) {print $2; exit}')
[ -n "$id" ] || { echo "no trusted \"$name\" certificate in $kc" >&2; exit 1; }
echo "$id $kc"
