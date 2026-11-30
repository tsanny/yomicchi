# Yomiscan

Yomiscan is a macOS menu bar app that looks up Japanese text anywhere on the screen, like the Yomitan browser extension. Hold the scan modifier (Shift by default) and move the mouse over text in any app or image. Yomiscan reads the screen around the cursor with Apple Vision and shows the dictionary entries in a popup.

It needs macOS 15 or later and the Command Line Tools. Xcode is not necessary.

## Build the app

```sh
scripts/build-app.sh
```

The script makes `dist/Yomiscan.app` with an ad-hoc signature.

## Run it

```sh
open dist/Yomiscan.app
```

The app has no Dock icon. Look for the 読 book icon in the menu bar.

## Grant Screen Recording

Yomiscan needs the Screen Recording permission to read the screen.

1. In the menu bar, click the Yomiscan icon.
2. Click **Grant Screen Recording…**. System Settings opens at **Privacy & Security > Screen & System Audio Recording**.
3. Turn on **Yomiscan**.
4. Quit Yomiscan and open it again.

If the app does not have the permission, the first scan also requests it.

Each build gets a new ad-hoc signature, and macOS ties the permission to the signature. After each rebuild, grant Screen Recording again. If the old Yomiscan entry stays in the list, remove it with the minus button first.

## Import a dictionary

Yomiscan reads Yomitan dictionary zip files, for example JMdict from the Yomitan dictionaries page.

1. In the menu bar, click the Yomiscan icon.
2. Click **Import Dictionary…** and select one or more `.zip` files.

The menu item shows the progress. The menu lists the dictionaries that you imported. They are stored in `~/Library/Application Support/Yomiscan/`.

## Scan text

- Hold the scan modifier and move the mouse over Japanese text. If you press the modifier and do not move the mouse, nothing happens, so you can type capital letters with Shift.
- To change the modifier, use **Scan Modifier** in the menu.
- Click a link in the popup to look up that word in place.
- Click outside the popup to close it.

## Add notes to Anki

Yomiscan adds notes through the AnkiConnect add-on, like Yomitan does. Anki must be open, with AnkiConnect installed.

1. In the menu bar, click the Yomiscan icon, then click **Anki Settings…**.
2. Make sure that **Server** is the AnkiConnect address (default `http://127.0.0.1:8765`), then click **Connect**.
3. Select the deck and the note type. The note type fills the field templates. For Lapis, the fields get the values of a Yomitan Lapis setup. For other note types, Yomiscan guesses from the field names.
4. Change the templates if necessary, then click **Save**.

To copy your Yomitan setup instead, click **Import Yomitan Settings…** and select a Yomitan settings export (Yomitan **Settings > Backup > Export Settings**). Yomiscan takes the current profile's deck, note type, field templates, tags, duplicate scope, custom JSON audio sources and compact tags setting.

The settings are stored in `~/Library/Application Support/Yomiscan/anki.json`.

In the popup, each entry has a button:

- **＋** adds the entry as a note.
- **✓** shows that the note is already in Anki. Click it to show the note in the Anki browser.
- **!** shows an error. Hold the pointer on it to see the message.

If the popup shows no buttons, Anki is not open or the settings are not complete.

A note gets this data from the scan:

- **Sentence**: the OCR line, cut at 。, ！ and ？ around the word. Yomiscan reads one line at a time, so a sentence that continues on the next line is cut at the end of the line.
- **Screenshot**: the screen region that Yomiscan read.
- **Document title**: the title of the window under the cursor.
- **Audio**: the first file from the first custom JSON audio source that has one (for example `http://localhost:8770/?term={term}&reading={reading}`).

The popup for a word link has no scan. Its sentence is the word and it has no screenshot.

### Field templates

Templates use Yomitan's `{marker}` syntax, and the markers give the same output as Yomitan's default templates. Yomiscan supports these markers:

`{expression}` `{reading}` `{furigana}` `{furigana-plain}` `{glossary}` `{glossary-brief}` `{glossary-no-dictionary}` `{glossary-first}` `{glossary-first-brief}` `{glossary-first-no-dictionary}` `{single-glossary-<dictionary>}` (also `-brief` and `-no-dictionary`) `{sentence}` `{cloze-prefix}` `{cloze-body}` `{cloze-body-kana}` `{cloze-suffix}` `{sentence-furigana}` `{sentence-furigana-plain}` `{frequencies}` `{frequency-harmonic-rank}` `{frequency-harmonic-occurrence}` `{frequency-average-rank}` `{frequency-average-occurrence}` `{tags}` `{conjugation}` `{dictionary}` `{dictionary-alias}` `{document-title}` `{search-query}` `{popup-selection-text}` `{screenshot}` `{audio}`

Other markers, for example the pitch accent markers, give empty text. The settings window shows them in orange.

The Lapis setup leaves **SentenceFurigana** empty, as a Yomitan Lapis setup does. If the AJT Japanese add-on is set to fill it from **Sentence** when a note is added, it does that for Yomiscan notes too. To fill it from Yomiscan, use `{sentence-furigana-plain}`.

### Test without Anki

`tools/mock-ankiconnect.py` acts as AnkiConnect on another port and logs each request. It refuses port 8765.

```sh
tools/mock-ankiconnect.py 8766 --log /tmp/mock.jsonl &
.build/debug/yomi anki-defaults --server http://127.0.0.1:8766 --deck "Japanese::Vocabulary::Mining Deck" --model Lapis > /tmp/anki.json
.build/debug/Yomiscan --ocr page.png 828 696 --lookup --anki-add --title "Page title" --anki-settings /tmp/anki.json
.build/debug/Yomiscan --settings-snapshot /tmp/settings.png --anki-settings /tmp/anki.json
```

`--anki-add` adds the top entry the same way as the ＋ button, with the image crop as the screenshot. Add `--anki-view` to also do what ✓ does.

`tools/anki-parity.py <yomitan-checkout> <sentence> <offset>` compares every marker with the output of Yomitan's own note builder. The one-time setup is at the top of `tools/yomitan-anki-oracle.mjs`.

## Debug OCR without Screen Recording

```sh
swift build --product Yomiscan
.build/debug/Yomiscan --ocr image.png            # all lines with per-character rects
.build/debug/Yomiscan --ocr image.png 164 41     # also the character at pixel (164, 41) and its lookup text
.build/debug/Yomiscan --ocr image.png 164 41 --lookup
.build/debug/Yomiscan --selftest                 # coordinate and popup placement checks
```

`--ocr` treats the image pixels as a screen capture at scale 1.

## Known limits

- The capture regions have a fixed size: 800 × 100 points for horizontal text and 240 × 700 points for vertical text. Large manga text can be bigger than these regions.
- Vertical text uses a slower recognizer, so a lookup takes 0.4 to 1.1 seconds. Yomiscan tries it only when the horizontal pass finds no character under the cursor.
- The OCR reads Japanese only.
- The popup has a fixed size of 420 × 300 points.
- Links in the popup that are not word lookups do not open.
- After you click ＋ or ✓, the popup page reloads and goes back to the top.
- Anki notes do not get dictionary images or dictionary styles (styles.css). Yomitan adds both.
