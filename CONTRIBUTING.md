# Contributing to Yomicchi

This guide is for people who change Yomicchi's code. To use the app, read the [README](README.md).

Bug reports and feature requests go in [GitHub issues](https://github.com/tsanny/yomicchi/issues/new/choose). For a pull request, run the checks in [Build and check](#build-and-check), and say in the description what you tested by hand. Add each change that users can see to [CHANGELOG.md](CHANGELOG.md).

By contributing, you agree that your work is licensed under [GPL-3.0-or-later](LICENSE), the license of the project.

## What you need

- macOS 15 or later.
- The Command Line Tools with Swift 6 (`xcode-select --install`). Xcode is not necessary.

The checks do not use XCTest, so they also run with only the Command Line Tools.

## Where the code is

- `Sources/YomiCore/`: the dictionary engine. It has the Yomitan zip importer, the SQLite store, the lookup with deinflection, the HTML renderer, and the Anki note builder and AnkiConnect client. It has no AppKit code.
- `Sources/Yomicchi/`: the menu bar app. It has the scan loop, the screen capture, the Vision OCR, the popup, and the Anki settings window.
- `Sources/yomi/`: the `yomi` command line tool, for imports, lookups, and the self test.
- `Tests/`: JSON test data that `yomi selftest` reads. Most of it is exported from Yomitan's own tests.
- `tools/`: scripts that export data from a Yomitan checkout, compare Yomicchi with Yomitan, and stand in for AnkiConnect.
- `scripts/`: the app bundle build and the local signing certificate.

## Build and check

Run these commands in the repository folder:

```sh
swift build
.build/debug/yomi selftest
.build/debug/Yomicchi --selftest
```

`yomi selftest` checks the deinflection rules against Yomitan's test cases, the furigana distribution, the Anki markers, the Yomitan settings import, and the HTML sanitizer. If JMdict is imported in the default database (`~/Library/Application Support/Yomicchi/`), it also checks seven lookups. To use another database, add `--db <path>`. `Yomicchi --selftest` checks the scan and popup geometry, the update decision, and the Yomitan detection in a temporary folder.

To run the full check that CI runs, use this script:

```sh
scripts/ci.sh
```

It builds, runs both self tests with an empty database, builds the app bundle, and shows its signature. It also does what **＋** and **✓** do on `Tests/taberu.png`, against the mock AnkiConnect (see [Test without Anki](#test-without-anki)) on port 8768, which answers `addNote` and `guiBrowse` after 2 seconds, as a real Anki with a large collection can. The words come from a one-word dictionary in a temporary home folder. CI (`.github/workflows/ci.yml`) runs it on a `macos-26` runner for each push and pull request to `main`.

## Build the app

```sh
scripts/build-app.sh
open dist/Yomicchi.app
```

`scripts/build-app.sh` builds for the chip of your Mac. To build one universal app for Apple silicon and Intel, add `--universal`. The version in the app comes from the latest `v*` tag.

macOS ties the Screen Recording permission of an ad-hoc signed app to that exact build, so it asks again after each build. To keep the permission, run this script once:

```sh
scripts/dev-signing.sh
```

The script makes one self-signed certificate in its own keychain, `~/.config/yomicchi/signing.keychain-db`, and adds that keychain to your keychain search list. macOS shows a password dialog to trust the certificate for code signing. After that, `scripts/build-app.sh` signs each build with the certificate, and the permission stays.

To check whether a bundle has the permission, run it through `open`, so that macOS checks the bundle and not your terminal:

```sh
open --stdout /tmp/yomicchi-access.txt dist/Yomicchi.app --args --screen-access
cat /tmp/yomicchi-access.txt
```

## Use the yomi tool

`yomi` uses the same engine as the app. Without `--db`, it uses the app's database.

```sh
.build/debug/yomi import JMdict_english.zip --db /tmp/yomi.db
.build/debug/yomi lookup 食べさせられなかった --db /tmp/yomi.db
.build/debug/yomi lookup 食べる --db /tmp/yomi.db --html > /tmp/popup.html
.build/debug/yomi lookup 食べる --db /tmp/yomi.db --html --anki add,added,error:timeout > /tmp/buttons.html
.build/debug/yomi anki-import Tests/yomitan-settings-v73.json
.build/debug/yomi audio 食べる --reading たべる --out /tmp/taberu.mp3
```

`audio` prints the source, URL, and size of the audio that **🔊** plays, from the sources in `anki.json` (or `--anki-settings <file>`). `--out` saves the file. `lookup --html` prints the popup page. `--anki` previews the popup buttons, one state per entry. `anki-import` prints the `anki.json` that a Yomitan settings export gives. Run `.build/debug/yomi` with no arguments to see every command.

## Debug OCR without Screen Recording

`Yomicchi --ocr` runs the scan on an image file instead of the screen. The image pixels stand in for a screen capture at scale 1.

```sh
.build/debug/Yomicchi --ocr page.png
.build/debug/Yomicchi --ocr page.png 164 41
.build/debug/Yomicchi --ocr page.png 164 41 --lookup
```

The first command prints every line with a rectangle for each character. With `x y`, it also prints the character at that pixel and the text that the lookup gets. With `--lookup`, it looks the text up in the app's database.

## Check the update check and the browser pause

```sh
.build/debug/Yomicchi --check-update
.build/debug/Yomicchi --check-update 0.1.0
.build/debug/Yomicchi --browsers 300 400
```

`--check-update` asks the GitHub API for the latest release and prints the decision. A version after it stands in for the version of the build. `--browsers` prints which browsers have Yomitan. With `x y` (screen points from the top left), it also prints the app of the window at that point and whether a scan there pauses.

## Test without Anki

`tools/mock-ankiconnect.py` answers the AnkiConnect actions that Yomicchi uses, keeps notes in memory, and logs each request as one JSON line. It refuses port 8765, where a real AnkiConnect listens.

Do not send a write action, such as `addNote` or `storeMediaFile`, to port 8765. That changes your real Anki collection.

```sh
tools/mock-ankiconnect.py 8766 --log /tmp/mock.jsonl &
.build/debug/yomi anki-defaults --server http://127.0.0.1:8766 --deck "Japanese::Vocabulary::Mining Deck" --model Lapis > /tmp/anki.json
.build/debug/Yomicchi --ocr page.png 164 41 --lookup --anki-states --anki-settings /tmp/anki.json
.build/debug/Yomicchi --ocr page.png 164 41 --lookup --anki-add --title "Page title" --anki-settings /tmp/anki.json
.build/debug/Yomicchi --settings-snapshot /tmp/settings.png --anki-settings /tmp/anki.json
.build/debug/yomi audio 食べる --reading たべる --store --anki-settings /tmp/anki.json
```

- `anki-defaults` reads the note type's fields from AnkiConnect and prints an `anki.json` with the default mapping.
- `--anki-states` only prints the button states for the top entries.
- `--anki-add` adds the top entry in the same way as the **＋** button, with the image crop as the screenshot. Add `--anki-view` to also do what **✓** does.
  Add `--anki-screenshot` to add the image file to the note as the camera button does.
  Add `--popup-html <file>` to write the popup page after the add.
- `--settings-snapshot` draws the Anki settings window to a PNG file.
- `yomi audio --store` stores the word's audio in Anki, as a note with `{audio}` does.
- `--anki-settings <file>` makes the app use that file instead of `~/Library/Application Support/Yomicchi/anki.json`.

The mock also serves a custom JSON audio source at `http://127.0.0.1:8766/audio?term={term}&reading={reading}`.

To test an update that Anki ignores, add `--ignore updateNoteFields` to the mock.

To test with a slow Anki, add `--delay <action>=<seconds>` to the mock, once for each action. For example, `--delay guiBrowse=3` makes **✓** wait 3 seconds for Anki's browser.

## Compare with Yomitan

Several parts of Yomicchi are Swift translations of Yomitan, and the tools in `tools/` keep them the same. Each tool takes the path of a Yomitan checkout.

```sh
node tools/export-transforms.mjs <yomitan-checkout> .
node tools/export-furigana-cases.mjs <yomitan-checkout> .
node tools/make-yomitan-settings-samples.mjs <yomitan-checkout> .
tools/anki-parity.py <yomitan-checkout> 彼女は昨日ケーキを食べてしまった。 9
```

- `export-transforms.mjs` writes the deinflection rules (`Sources/YomiCore/JaTransformsData.swift`) and their test cases (`Tests/ja-deinflect-cases.json`).
- `export-furigana-cases.mjs` writes `Tests/ja-furigana-cases.json`.
- `make-yomitan-settings-samples.mjs` writes the two Yomitan settings samples in `Tests/`.
- `anki-parity.py` renders every Anki marker for the word at a character offset in a sentence, with Yomicchi and with Yomitan's own note builder, and prints each difference. It needs `swift build`, a dictionary in the app's database, Node.js, and a one-time setup that is described at the top of `tools/yomitan-anki-oracle.mjs`.

## Make a release

```sh
scripts/package.sh
```

The script builds the universal app and writes `dist/Yomicchi-<version>.dmg` and `dist/Yomicchi-<version>.zip`, a `.sha256` file for each, and the PyPI wheel `dist/yomicchi-<version>-py3-none-macosx_15_0_universal2.whl`. For a public release, push a `v*` tag, such as `v0.2.0`. The release workflow (`.github/workflows/release.yml`) runs `scripts/ci.sh` and `scripts/package.sh`, and makes a draft GitHub release with the five files. A maintainer adds the notes from `CHANGELOG.md` and publishes the draft by hand.

Publishing the draft starts `.github/workflows/pypi.yml`, which uploads the release's wheel to PyPI. A version on PyPI can never be uploaded again, so check the draft before you publish it. The workflow uses PyPI trusted publishing, so the repo stores no PyPI token. Set it up once on pypi.org, under **Your account > Publishing > Add a new pending publisher**: project `yomicchi`, owner `tsanny`, repository `yomicchi`, workflow `pypi.yml`, environment `pypi`. Also create an environment named `pypi` in the GitHub repo settings.

`scripts/build-wheel.py <Yomicchi.app> <out dir>` builds the wheel on its own. It uses only the Python standard library, takes the version from the app's `Info.plist` (a dev build becomes `X.Y.Z.dev0`), and gives the same bytes for the same input. The wheel holds the signed app and the `yomicchi` launcher in `python/yomicchi/`, and `python/README.md` is its PyPI page.

Release builds are signed with a Developer ID Application certificate and notarized by Apple. The workflow uses these repo secrets:

- `SIGNING_P12` and `SIGNING_P12_PASSWORD`: the `.p12` (base64) with the certificate, its private key, and Apple's Developer ID intermediate certificate. `scripts/ci-signing.sh` loads it on the throwaway runner and refuses to run anywhere else.
- `APPLE_ID`, `APPLE_APP_PASSWORD`, and `APPLE_TEAM_ID`: the Apple account, an app-specific password for it, and the team ID, for `notarytool`.

`scripts/package.sh` sends the app to Apple and staples the ticket to it. It then builds the zip, the disk image, and the wheel from the stapled app, and notarizes and staples the disk image too. Without the Apple secrets, the build is signed but not notarized. Without `SIGNING_P12`, for example in a fork, releases get an ad-hoc signature. macOS ties a user's Screen Recording permission to the team ID, so a renewed certificate from the same team keeps it.

Local builds signed by `scripts/dev-signing.sh` use a different certificate than releases. If you switch between a release and a local build on the same Mac, macOS asks for Screen Recording again.

## Commit messages

Use conventional commits in the form `type(scope): subject`, for example `fix(anki): keep the deck when the note type changes`. The scope is a part of the product, such as `core`, `ocr`, `scanner`, `popup`, `menu`, `anki`, `cli`, `release`, `ci`, or `docs`. Write commits, comments, and docs in English.
