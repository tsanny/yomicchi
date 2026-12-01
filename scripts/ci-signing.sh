#!/bin/sh
# GitHub Actions only: loads the release certificate from the repo secrets, so every release has
# the same signature and users keep their Screen Recording grant when they update.
# Appends SIGNING=<identity> <keychain> to $GITHUB_ENV for build-app.sh.
# Needs SIGNING_P12 (the .p12, base64) and SIGNING_P12_PASSWORD. Without them, releases stay ad-hoc.
set -eu
name="Yomicchi Release Signing"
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

# codesign signs only with a trusted identity. The runner is thrown away after the job.
security find-certificate -c "$name" -p "$kc" > "$RUNNER_TEMP/release-cert.pem"
sudo security add-trusted-cert -d -r trustRoot -p codeSign -k /Library/Keychains/System.keychain "$RUNNER_TEMP/release-cert.pem"

id=$(security find-identity -v -p codesigning "$kc" | awk -v n="\"$name\"" 'index($0, n) {print $2; exit}')
[ -n "$id" ] || { echo "\"$name\" is not a valid signing identity" >&2; exit 1; }
echo "SIGNING=$id $kc" >> "$GITHUB_ENV"
echo "release builds are signed by $id"
