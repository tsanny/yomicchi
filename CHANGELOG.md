# Changelog

This file lists the notable changes in each release of Yomicchi. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the version numbers follow [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- A camera button beside a word already in Anki captures the entire screen, a window, or a portion of the screen.
  Yomicchi adds the image to the note fields that use `{screenshot}`.
- After **＋**, **↻** or the camera, a message in the popup says what Anki saved, such as the deck of a new note.
- Turn on **Developer Mode** in **About Yomicchi** to see the OCR area while you hold the scan key.
  It boxes each character that the OCR read, and shows how long the scan, lookup, and popup took.
  You can also resize the horizontal and vertical areas.
  The outline also shows the CPU, GPU, and memory that Yomicchi used for the scan, and **About Yomicchi** shows its
  live usage.

### Changed

- When **＋**, **↻** or **✓** fails, a message says why and you can click again. Before, **!** replaced the buttons.
- Lookups of vertical text are faster. Yomicchi reads only the column under the pointer, and it takes one screen
  capture for each scan instead of a second one for vertical text. That capture is larger than before: 800 × 700 points
  by default, not 800 × 100.
- The popup opens sooner after each scan, because its page is built once and not twice.

### Fixed

- **↻** reports an error when Anki ignores the update, as it can while the note is open in Anki's browser.
- Characters that the edge of the OCR area cuts no longer reach the lookup or the Anki sentence. Before, the OCR
  misread them, for example 待っていた as 待ってし.
- Large text is read right more often. For text more than half as tall as the strip, or half as wide as the column,
  Yomicchi reads again in an area 4 characters across. Large vertical text no longer reads as junk horizontal text.
- Vertical text next to a horizontal caption, as in manga, now gets a popup. Before, the caption kept Yomicchi from
  reading the column. Now it reads the column whenever the strip has no character under the pointer.

## [0.3.0] - 2026-12-14

### Added

- Hold the scan key over a word in the popup to look it up in a second popup, as in Yomitan. It opens up to three more popups, each inside the last. To turn it off, uncheck **Scan Text in Popups** in the menu.
- A word already in Anki shows ＋ beside ✓, so you can add it again, as Yomitan does by default. The Anki settings' **When a duplicate is found** sets this, as in Yomitan: **Prevent adding** shows ✓ only, and **Allow overwriting** shows ↻, which updates the note in Anki. Each field then has its own overwrite rule, such as fill only when empty (the default), append or replace. ✓ and ↻ look only at notes of the note type you add with.

### Fixed

- The Anki Settings and Dictionaries windows come to the front when picked in Mission Control. While one is open, Yomicchi shows a Dock icon and its own menu bar, so **⌘C**, **⌘V**, **⌘Z** and **⌘W** work in the settings.
- The popup and Anki cards show a dictionary with its own styles, such as Jitendex, as Yomitan does: the tags, example sentences and notes keep their colors and spacing. Import the dictionary again to get this. The Dictionaries window shows which dictionaries to import again.

## [0.2.3] - 2026-12-07

### Fixed

- **✓** no longer turns into **!** when Anki takes more than a second to open its browser.

## [0.2.2] - 2026-12-07

### Fixed

- The pointer stays the normal arrow over the spinner on **＋**. 0.2.1 showed the busy cursor there too.

## [0.2.1] - 2026-12-07

### Changed

- While a note is being added, **＋** shows a spinner and takes no more clicks.

### Fixed

- A note that is still being added when you close the popup or look up another word keeps its spinner. Look the word up again and its button shows the spinner, then **✓** or **!**, and you cannot add the note a second time.
- Buttons and links in the popup work on the first click. Before, the first click only focused the popup.
- The pointer turns into a hand over buttons and links in the popup. While the pointer is over the popup, the popup has the keyboard focus, so **⌘C** copies its selected text. The focus goes back to your app when the pointer leaves.

## [0.2.0] - 2026-12-03

### Added

- Yomicchi pauses over the windows of browsers that have Yomitan, so you do not get two popups. It finds Yomitan in Chrome, Chromium, Edge, Brave, Vivaldi, Arc, Opera, Firefox, Zen, LibreWolf, and Floorp. To scan in those browsers too, turn off **Pause in Browsers with Yomitan** in the menu.
- Update check. Yomicchi asks GitHub for the latest release once a day, and the menu shows **Update to X.Y.Z…** when there is a new one. **Check for Updates…** checks now. To turn off the daily check, run `defaults write dev.yomicchi.app checkForUpdates -bool false`.
- **🔊** next to each popup entry plays the word's audio, as in Yomitan. It changes to **🔇** when no source has the word. **Play Audio Automatically** in the menu plays the first entry of each new popup. It is off by default.
- JapanesePod101, LanguagePod101, and Jisho are audio sources, as in Yomitan. After the sources in **Anki Settings… > Audio**, Yomicchi tries those of the three that are not in your list, so common kana words such as これ and ありがとう have audio. To ask only your own sources, turn off **Also try JapanesePod101, LanguagePod101 and Jisho**. Notes with `{audio}` get the same audio as **🔊**. A Yomitan settings import now keeps these sources and Yomitan's **Enable Default Audio Sources** setting too.
- `yomi audio <term>` prints the audio that **🔊** would play.
- **Dictionaries…** in the menu opens one window for your dictionaries. Download the recommended dictionaries (JMdict, JMnedict, and the JPDB and BCCWJ frequency lists) with one click, import zip files, delete a dictionary, and change the order. As in Yomitan, the popup shows definitions and frequencies from a higher dictionary first.

### Changed

- **Dictionaries…** replaces the **Import Dictionary…** and **Get Dictionaries…** menu items.
- Pressing the scan key looks up the text under the cursor at once, as in Yomitan, so you no longer need to move the mouse first. If you typed in the last second, the press does not scan, and a key typed while the scan key is down closes that popup.
- The popup opens without waiting for Anki, and the ＋ and ✓ buttons appear when Anki answers.
- Pointing between words or lines of horizontal text no longer runs the slower vertical text pass.

## [0.1.1] - 2026-12-02

### Added

- A disk image download, `Yomicchi-<version>.dmg`. Open it and drag Yomicchi onto Applications.

### Changed

- Releases are signed with a Developer ID and notarized by Apple, so macOS opens them without the **Open Anyway** steps. When you update from 0.1.0, remove the old Yomicchi entry from **Screen & System Audio Recording** and turn Yomicchi on again. You need to do this only once.
- The menu bar icon is now よ inside four corner marks, like a screenshot frame.

### Fixed

- The message for a missing dictionary now names the menu bar icon that Yomicchi shows.

## [0.1.0] - 2026-12-01

The first public release.

### Added

- A menu bar app for macOS 15 and later. Hold Shift by itself and move the pointer over Japanese text in any app, image, or video to look it up. The scan key can also be Option, Control, or Command.
- On-device OCR with Apple's Vision framework, for horizontal text and for vertical text.
- A popup with the dictionary entries and a box over the matched text. Links in a definition open the linked word in the same popup. Escape or a click outside closes it.
- Import of Yomitan dictionary zip files, with term dictionaries and frequency dictionaries. **Get Dictionaries…** in the menu opens the JMdict for Yomitan downloads.
- **About Yomicchi** and **Yomicchi on GitHub…** in the menu.
- A lookup engine that follows Yomitan. It uses Yomitan's deinflection rules and passes all 1446 of Yomitan's deinflection test cases. It also has Yomitan's text variants, such as half-width katakana and long emphatic vowels, and Yomitan's sorting, grouping, frequencies, and tags.
- Anki notes through AnkiConnect. **＋** in the popup adds a note, and **✓** opens an existing note in the Anki browser.
- An Anki settings window, with the Lapis field mapping by default and an import of Yomitan settings exports.
- Yomitan's `{marker}` field templates, with the same output as Yomitan's default templates. A note gets its sentence from the OCR line, and can get the screenshot, the window title, and word audio from custom JSON audio sources.
- The `yomi` command line tool, with `import`, `lookup`, `selftest`, `anki-render`, `anki-import`, and `anki-defaults`.
- Developer tools: a mock AnkiConnect server, a field-by-field comparison with Yomitan's own Anki note builder, and `Yomicchi --ocr` to test the scan on an image file.
- A PyPI package: `pipx install yomicchi` or `uv tool install yomicchi`, then `yomicchi` to start the app.
- `scripts/build-app.sh` to build the app bundle, `scripts/package.sh` to make the release zip, `scripts/ci.sh` for the full check, and `scripts/dev-signing.sh` to keep the Screen Recording permission across local builds. CI runs the check on each push and pull request, and a `v*` tag makes a draft release.

[Unreleased]: https://github.com/tsanny/yomicchi/compare/v0.3.0...HEAD
[0.3.0]: https://github.com/tsanny/yomicchi/releases/tag/v0.3.0
[0.2.3]: https://github.com/tsanny/yomicchi/releases/tag/v0.2.3
[0.2.2]: https://github.com/tsanny/yomicchi/releases/tag/v0.2.2
[0.2.1]: https://github.com/tsanny/yomicchi/releases/tag/v0.2.1
[0.2.0]: https://github.com/tsanny/yomicchi/releases/tag/v0.2.0
[0.1.1]: https://github.com/tsanny/yomicchi/releases/tag/v0.1.1
[0.1.0]: https://github.com/tsanny/yomicchi/releases/tag/v0.1.0
