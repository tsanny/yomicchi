#!/bin/sh
# GitHub Actions only: loads the release certificate from the repo secrets, so every release has
# the same signature and users keep their Screen Recording grant when they update.
# Appends SIGNING=<identity> <keychain> to $GITHUB_ENV for build-app.sh and package.sh.
# Needs SIGNING_P12 (the .p12, base64) and SIGNING_P12_PASSWORD. Without them, releases stay ad-hoc.
# The .p12 holds a Developer ID Application certificate with its Apple intermediate, or the older self-signed one.
set -eu
[ "${GITHUB_ACTIONS:-}" = true ] || { echo "ci-signing.sh runs only on GitHub Actions, because it changes the machine's certificate trust" >&2; exit 1; }
[ -n "${SIGNING_P12:-}" ] || { echo "no SIGNING_P12 secret, so this release has an ad-hoc signature"; exit 0; }

kc="$RUNNER_TEMP/release-signing.keychain-db"
pw=$(openssl rand -hex 16)
printf %s "$SIGNING_P12" | base64 -D > "$RUNNER_TEMP/id.p12"
security create-keychain -p "$pw" "$kc"
security set-keychain-settings "$kc"
security unlock-keychain -p "$pw" "$kc"
security import "$RUNNER_TEMP/id.p12" -k "$kc" -f pkcs12 -P "$SIGNING_P12_PASSWORD" -T /usr/bin/codesign >/dev/null
rm -f "$RUNNER_TEMP/id.p12"
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$pw" "$kc" >/dev/null
security list-keychains -d user -s "$kc" $(security list-keychains -d user | tr -d '"')

# codesign signs only with a valid identity. A Developer ID one is valid as soon as it is imported.
# A self-signed one is valid only after it is trusted. The runner is thrown away after the job.
valid() { security find-identity -v -p codesigning "$kc" | awk '$1 == "1)" {print $2}'; }
id=$(valid)
if [ -z "$id" ]; then
    security find-certificate -p "$kc" > "$RUNNER_TEMP/release-cert.pem"
    sudo security add-trusted-cert -d -r trustRoot -p codeSign -k /Library/Keychains/System.keychain "$RUNNER_TEMP/release-cert.pem"
    id=$(valid)
fi
[ -n "$id" ] || { echo "SIGNING_P12 has no valid signing identity" >&2; exit 1; }
echo "SIGNING=$id $kc" >> "$GITHUB_ENV"
echo "release builds are signed by $id"
