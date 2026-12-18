<p align="center">
	<img src="assets/logo.png" width="160" alt="Yomicchi logo">
</p>

<h1 align="center">Yomicchi</h1>

<p align="center">
	Hold Shift over Japanese text anywhere on your Mac and look it up in your Yomitan dictionaries.<br>
	Add the word to Anki in one click. Free and open source.
</p>

<p align="center">
	<a href="https://github.com/tsanny/yomicchi/releases/latest">Download for macOS</a> &nbsp;·&nbsp; or <code>pipx install yomicchi</code>
</p>

![Yomicchi popups over a vertical novel page, a paused video subtitle, a visual novel, System Settings and Weather in Japanese, and the added card in Anki's browser.](assets/showcase.png)

Yomicchi is a menu bar app for macOS. It works on text in any app, image, game, or video. Apple's Vision framework reads the text on your Mac, and a dictionary engine looks it up. It is a native Swift app. It has no Electron and no bundled browser engine, and no Python runs inside it. The popup uses the web view that macOS already includes.

## Contents

- [Install](#install)
- [Use](#use)
- [How it works and why it needs Screen Recording](#how-it-works-and-why-it-needs-screen-recording)
- [Add words to Anki](#add-words-to-anki)
- [FAQ](#faq)
- [Similar projects](#similar-projects)
- [AI and LLM use](#ai-and-llm-use)
- [Known limits](#known-limits)
- [Future plans](#future-plans)
- [Build from source](#build-from-source)
- [Credits and license](#credits-and-license)

## Install

You need macOS 15 or later.

### Download the app (recommended)

1. Download `Yomicchi-<version>.dmg`, for example `Yomicchi-0.1.1.dmg`, from the [latest release](https://github.com/tsanny/yomicchi/releases/latest).
2. Open it, and drag **Yomicchi** onto **Applications**.
3. Open Yomicchi from your **Applications** folder. macOS asks once whether to open an app from the internet. Click **Open**.

### Or install with pipx or uv

1. Install Yomicchi:

	```sh
	pipx install yomicchi    # or: uv tool install yomicchi
	```

3. Start it:

	```sh
	yomicchi
	```

### Give Yomicchi the Screen Recording permission

Yomicchi needs this permission to read the text under the pointer. [How it works](#how-it-works-and-why-it-needs-screen-recording) explains what it captures.

1. In the menu bar, click the Yomicchi icon (よ).
2. Click **Grant Screen Recording…**. System Settings opens at **Privacy & Security > Screen & System Audio Recording**.
3. Turn on **Yomicchi**.
4. When macOS asks, click **Quit & Reopen**. If it does not ask, quit Yomicchi from its menu and open it again.

If you skip these steps, the first scan asks for the permission.

### Get a dictionary

Yomicchi comes with no dictionary. It reads the same dictionary zip files as Yomitan.

1. In the Yomicchi menu, click **Dictionaries…**.
2. Under **Recommended**, click **Download** next to **JMdict (English)**. Yomicchi downloads the dictionary from GitHub and imports it.

To add another Yomitan dictionary, click **Import…** in the same window, and select one or more `.zip` files.

### Update Yomicchi

To see which version you have, click **About Yomicchi** in the menu, or run `yomicchi --version`.

If you installed with pipx or uv:

1. Quit Yomicchi from its menu.
2. Run `pipx upgrade yomicchi`, or `uv tool upgrade yomicchi`.
3. Run `yomicchi`.

If you downloaded the app:

1. Quit Yomicchi from its menu.
2. Download the new disk image from the [latest release](https://github.com/tsanny/yomicchi/releases/latest). Open it, and drag **Yomicchi** onto **Applications**. When the Finder asks, click **Replace**.
3. Open Yomicchi.

Your dictionaries, Anki settings and the Screen Recording permission stay as they are. If scans do not work after an update, open **System Settings > Privacy & Security > Screen & System Audio Recording**, and turn **Yomicchi** off, then on again.

## Use

Point at Japanese text and press **Shift** by itself. A popup shows the dictionary entries for the word under the pointer, and a box marks the matched text. Keep Shift down and move the pointer to look up other words.

- To use another key, choose **Option**, **Control**, or **Command** in **Scan Modifier** in the menu.
- To look up a word in a definition, click its link. The new entry opens in the same popup.
- To hear a word, click **🔊** next to it. If no audio source has the word, the button changes to **🔇**. The audio comes from the sources in **Anki Settings… > Audio** (JapanesePod101, LanguagePod101, and Jisho by default), and you do not need Anki for it.
- To hear the first entry of each new popup, turn on **Play Audio Automatically** in the menu.
- If Yomitan is installed in a browser, Yomicchi does nothing over that browser's windows, so you do not get two popups. Hold the pointer on **Pause in Browsers with Yomitan** in the menu to see which browsers have Yomitan. To scan in those browsers too, turn the item off. Yomicchi finds Yomitan from the Chrome Web Store, the Edge Add-ons store, and Firefox Add-ons in Chrome, Chromium, Edge, Brave, Vivaldi, Arc, Opera, Firefox, Zen, LibreWolf, and Floorp.

### Inspect a scan

Open **About Yomicchi** from the menu bar and turn on **Developer Mode**. Hold the scan key over text to see the
area Yomicchi captures. The outline stops at the edge of the display. Yomicchi first reads a strip of that area for
horizontal text. With no character under the pointer, it reads the column there and the outline turns teal. For text
more than half as large as the strip or the column, it reads a strip or column 4 characters across instead. When the
scan ends, the outline shows its timings, a green box for each character that the OCR read, and a pink box for the
character under the pointer. A second line shows the CPU and GPU that Yomicchi used during that scan, and its memory
at the end.

A character without a green box at the end of the area is one that the edge may cut. The OCR misreads those, so
Yomicchi leaves them out of the lookup and the Anki sentence. The edge of the display cuts nothing.

**About Yomicchi** shows the capture, recognition, dictionary query, and popup times of the last scan, and the text
that the OCR read. Keep the window open to watch them while you scan another app.

**Live usage** in the window shows what Yomicchi used in the last second: CPU, where 100% is one full core, memory,
Neural Engine memory, and GPU. GPU shows a dash until Yomicchi uses the GPU, or if macOS does not report it. These
values update only while the window is open and **Developer Mode** is on.

In **About Yomicchi**, adjust the width and height of the horizontal and vertical areas in screen points. The outline
covers both. Turn off **Developer Mode** to hide the outline and use the default sizes again.

## How it works and why it needs Screen Recording

**Yomicchi does not record your screen and saves a screenshot only when you ask it to.
It sends nothing to the internet on its own, except a version check that you can turn off.**

Yomicchi must see the pixels under the pointer to read them, and macOS gives that access only through the Screen Recording permission. These are the exact limits. You can check each one in [`Scanner.swift`](Sources/Yomicchi/Scanner.swift), [`OCR.swift`](Sources/Yomicchi/OCR.swift), and [`Capture.swift`](Sources/Yomicchi/Capture.swift).

- **When it scans.** Hold the scan key by itself with no mouse button down.
  Yomicchi scans once when you press the key, unless you typed in the last second.
  It scans again each time the pointer moves at least 3 points. Over a browser that has Yomitan, it captures nothing.
  When the key is up, Yomicchi captures nothing unless you click the camera button.
- **What it captures.** By default, Yomicchi takes one 800 × 700 point image around the pointer for each scan. In it,
  Yomicchi reads an 800 × 100 point strip for horizontal text. If none is under the pointer, it reads a 240 × 700 point
  column for vertical text. For large text, it reads a larger part of the same image. It does not read the rest. You can
  [change these sizes](#inspect-a-scan) in Developer Mode. Each capture uses ScreenCaptureKit's
  `SCScreenshotManager.captureImage` for a single still image. It leaves out the pointer and Yomicchi's own windows.
- **Scan images.** Apple's Vision framework reads the text on your Mac.
  The scan stays in memory for the current popup. If your template includes `{screenshot}`, adding or updating a note
  can send the scan to your configured AnkiConnect server. The default Lapis templates omit this marker.
- **Camera button.** It takes one still image and never records video. An image of the entire screen stays in memory.
  For a window or a portion, macOS writes the image to a private temporary folder, which Yomicchi reads and deletes.
  Then the image goes to your configured AnkiConnect server. If you press **Escape**, nothing is saved or sent.
- **Window titles.** When it scans, Yomicchi reads the title of the window under the pointer. It uses the title only for `{document-title}` in an Anki note when you click **＋**. The default Lapis setup puts it in the **MiscInfo** field. It also reads which app owns that window, to pause in browsers with Yomitan.
- **Browser profiles.** To find Yomitan, Yomicchi lists the profile folders of each browser and checks whether Yomitan's extension folder or file is in them. It reads nothing in those folders.
- **Network.** Yomicchi connects only to GitHub for the update check and when you click **Download** in **Dictionaries…**, to your audio sources, and to addresses in your Anki settings. When Anki is set up, Yomicchi asks AnkiConnect (`http://127.0.0.1:8765` by default) after each lookup whether to show **＋** or **✓**, and it calls AnkiConnect when you click them. It sends a word to your audio sources only when you click **🔊**, when **Play Audio Automatically** is on, or when you add a note whose template uses `{audio}`. By default, it asks JapanesePod101 (`assets.languagepod101.com`, the word and its reading), then the LanguagePod101 dictionary (`www.japanesepod101.com`, the word), then Jisho (`jisho.org`, the word), and stops at the first source that has audio. A custom JSON source gets the word and its reading. Yomicchi then downloads the audio file from the address that the source gives, for example `cdn.innovativelanguage.com`, `d1pra95f92lrn3.cloudfront.net`, or `d1vjc5dkcd3yh2.cloudfront.net`. To ask only the sources in your list, turn off **Also try JapanesePod101, LanguagePod101 and Jisho** in **Anki Settings… > Audio**. To check for updates, it asks GitHub for the latest release version (`https://api.github.com/repos/tsanny/yomicchi/releases/latest`) about 10 seconds after it starts and then once a day. The request has no personal data, and its user agent is `Yomicchi/<version>`. [Update Yomicchi](#update-yomicchi) shows how to turn it off. There are no analytics and no telemetry. A dictionary import reads a local zip file. The popup page cannot load anything from the network, because its Content Security Policy is `default-src 'none'`.
- **The "Screen & System Audio Recording" name.** Since macOS 15, screen and system audio share one permission with that name. Yomicchi uses only the screen part, for still images, and it has no code that captures audio. The only privacy usage key in its `Info.plist` is `NSScreenCaptureUsageDescription`. Without the microphone and camera keys, macOS does not let an app use them.
- **Pronunciation audio is not recorded.** The word audio in the popup and in Anki notes is a file that Yomicchi downloads from an audio source. It has nothing to do with system audio.
- **No Accessibility permission and no keylogging.** Yomicchi reads which modifier keys are down, through `CGEventSource.flagsState`, and how long ago any key was pressed, through `CGEventSource.secondsSinceLastEventType`, so that pressing Shift while you type does not scan. Neither needs a permission, and neither tells Yomicchi which keys you type.
- **No video recording.** Yomicchi has no code that records video. It takes only the still images described above.

You can watch Yomicchi with any network monitor. You can remove the permission at any time in **System Settings > Privacy & Security > Screen & System Audio Recording**.

## Add words to Anki

Yomicchi adds notes through the [AnkiConnect](https://ankiweb.net/shared/info/2055492159) add-on, as Yomitan does. Anki must be open, with AnkiConnect installed.

1. In the Yomicchi menu, click **Anki Settings…**.
2. Check that **Server** is the AnkiConnect address (by default `http://127.0.0.1:8765`), then click **Connect**.
3. Select the deck and the note type. For the Lapis note type, the fields get the same values as a Yomitan Lapis setup. For other note types, Yomicchi guesses from the field names.
4. Change the field templates if you want, then click **Save**.

To copy your Yomitan setup instead, click **Import Yomitan Settings…**, and select a Yomitan settings export (in Yomitan, **Settings > Backup > Export Settings**). Yomicchi takes the deck, note type, field templates, tags, duplicate scope, audio settings, and compact tags setting of the current profile. Of the audio sources, it keeps JapanesePod101, LanguagePod101, Jisho, and custom JSON.

The popup shows these Anki buttons.

- **＋** adds the entry as a note.
- **✓** shows that the note is already in Anki. Click it to open the note in the Anki browser.
- The camera adds a screenshot to a note that already has a **✓**.
- **!** shows why Yomicchi cannot add the entry. Hold the pointer on it to see the message.

After **＋**, **↻** or the camera, a message at the bottom of the popup says what was saved, such as
**Added 食べる to Mining Deck**. If a button fails, the message says why, and you can click the button again.
If you closed the popup before it failed, an alert shows the message.
Anki may not save a change to a note that is open in its browser, so close the note there first.

If the popup shows no buttons, Anki is not open or the settings are not complete.

To attach a screenshot, follow these steps.

1. In **Anki Settings…** under **Fields**, enter `{screenshot}` in your image field, such as **Picture** in Lapis.
   Click **Save**. This marker also includes the scan image when you add a word with **＋**.
2. Look up a word that has **✓** and click the camera.
3. Choose **Capture Entire Screen**, **Capture Selected Window**, or **Capture Selected Portion**.
   Press **Escape** to cancel.

Yomicchi appends the image to each field with `{screenshot}` and keeps existing text and images.
If you just added the note, the screenshot goes to that note. Otherwise, it goes to the first matching note.

When you add a word, Yomicchi uses the following data from the scan.

- **Sentence.** The OCR line, cut at 。, ！, and ？ around the word. Yomicchi reads one line at a time, so a sentence that continues on the next line stops at the end of the line.
  A long line stops at the edge of the [area that Yomicchi reads](#inspect-a-scan).
- **Screenshot.** The strip or column that Yomicchi read, not the whole image that it captured.
- **Document title.** The title of the window under the pointer.
- **Audio.** The same audio that **🔊** plays. Yomicchi tries the sources in **Audio** in order and takes the first audio it finds. A source is `jpod101`, `language-pod-101`, `jisho`, or a custom JSON URL, for example `http://localhost:8770/?term={term}&reading={reading}`. With no sources, it uses JapanesePod101. When **Also try JapanesePod101, LanguagePod101 and Jisho** is on, Yomicchi then tries those of the three that are not in your list, in that order. This is Yomitan's **Enable Default Audio Sources**, and it is on by default.

A popup opened from a word link uses the word as its sentence and has no scan image.
You can still use the camera once the word is in Anki.

### Field templates

Templates use Yomitan's `{marker}` syntax, and each marker gives the same output as Yomitan's default templates. Yomicchi supports these markers:

`{expression}` `{reading}` `{furigana}` `{furigana-plain}` `{glossary}` `{glossary-brief}` `{glossary-no-dictionary}` `{glossary-first}` `{glossary-first-brief}` `{glossary-first-no-dictionary}` `{single-glossary-<dictionary>}` (also `-brief` and `-no-dictionary`) `{sentence}` `{cloze-prefix}` `{cloze-body}` `{cloze-body-kana}` `{cloze-suffix}` `{sentence-furigana}` `{sentence-furigana-plain}` `{frequencies}` `{frequency-harmonic-rank}` `{frequency-harmonic-occurrence}` `{frequency-average-rank}` `{frequency-average-occurrence}` `{tags}` `{conjugation}` `{dictionary}` `{dictionary-alias}` `{document-title}` `{search-query}` `{popup-selection-text}` `{screenshot}` `{audio}`

Other markers, such as the pitch accent markers, give empty text. The settings window shows them in orange.

The Lapis setup leaves **SentenceFurigana** empty, as a Yomitan Lapis setup does. If the AJT Japanese add-on fills it from **Sentence** when a note is added, it does that for Yomicchi notes too. To fill it from Yomicchi, use `{sentence-furigana-plain}`.

Yomicchi stores these settings in `~/Library/Application Support/Yomicchi/anki.json`.

## FAQ

### Why does Yomicchi need Screen Recording?

It reads text from the pixels on the screen, and macOS allows that only with this permission. [How it works](#how-it-works-and-why-it-needs-screen-recording) lists what it captures, when it captures, and where the image goes.

### How is it different from Live Text and Look Up?

Live Text makes text in photos selectable in apps such as Preview, Photos, and Safari. You then select a word, Control-click it, and choose **Look Up**, which shows Apple's built-in dictionaries. Yomicchi works on any pixels on the screen, also in games and videos, with one key and no selection. It uses the Yomitan dictionaries that you choose, shows how a word was conjugated (for example 食べさせられなかった « causative « potential or passive « negative « -た), and adds Anki notes.

### How is it different from Yomitan?

Yomitan reads the text of web pages in the browser, so it never misreads a character. Yomicchi reads pixels, so it also works outside the browser, but Apple Vision can misread a character. Both use the same dictionaries. In the browser, Yomitan is the better choice, so Yomicchi pauses in browsers where Yomitan is installed.

### Which dictionaries work?

Yomitan term dictionaries, such as JMdict for Yomitan, and frequency dictionaries. Yomicchi skips kanji dictionaries, and it does not show pitch accent *yet*.

### Where do I report a bug?

Click **Yomicchi on GitHub…** in the menu, and open an issue. The bug report form asks for the version that **About Yomicchi** shows.

### How do I remove Yomicchi?

Quit Yomicchi from its menu. If you installed it with pipx or uv, run `pipx uninstall yomicchi` or `uv tool uninstall yomicchi`. Otherwise, delete `Yomicchi.app`. Your dictionaries and Anki settings are in `~/Library/Application Support/Yomicchi/`, so delete that folder too. Then remove Yomicchi from **System Settings > Privacy & Security > Screen & System Audio Recording**.

## Similar projects

These free, open-source apps also look up Japanese text on the screen. One of them may suit you better.

- **[meikipop](https://github.com/rtr46/meikipop)** is a fast and popular OCR popup dictionary for Windows, Linux, and macOS. Point at text anywhere on the screen and press a hotkey to look it up. It is designed to do that one thing very well, with near-instant lookups. It does not support Anki integration.
- **[MacPopup](https://github.com/AuroraWright/MacPopup)** is a native macOS overlay that looks words up through the Yomitan in your browser, so it uses your Yomitan dictionaries, look, and Anki templates. It has text hooks, several OCR engines, and controller support, which makes it a strong choice for games and visual novels.
- **[Kimochi](https://github.com/hamstu/kimochi)** is a reading app for games and visual novels on macOS, Windows, Linux, and the Steam Deck. It has OCR, popup dictionaries, text hooking, sentence audio, and a reading log with stats.

Yomicchi does less. I built it for my own day-to-day use. It is a small Mac app that needs no browser. Hold a key over any text, read the Yomitan dictionaries you imported, and add the word to Anki.

## AI and LLM use

Yomicchi was built with the help of coding agents. LLMs wrote most of the code. How the code is checked:

- The deinflection rules and their 1,446 test cases are exported from Yomitan's source with `tools/export-transforms.mjs`. The self-test runs every case.
- The 64 furigana test cases come from Yomitan with `tools/export-furigana-cases.mjs`.
- The Anki field output is compared with Yomitan's own renderer with `tools/anki-parity.py`.
- CI builds the app and runs both self-tests on every push to `main` and on every pull request.

Yomicchi uses no language model and no AI service. Apple's Vision framework reads the text on your Mac. Nothing goes to an AI service.

## Known limits

- The OCR reads Japanese only.
- Yomicchi reads text up to 550 points to the right of the pointer, or below it in vertical text. Of text larger than
  about 100 points, the lookup gets only the first few characters. You can [resize the areas in Developer
  Mode](#inspect-a-scan).
- Vertical text takes longer. Yomicchi reads it only when the strip has no character under the pointer. Over empty
  space next to horizontal text, a scan reads both and takes 120 to 150 ms longer.
- The popup has a fixed size of 420 × 300 points.
- Links in the popup that are not word lookups do not open.
- After you click **＋** or **✓**, the popup page reloads and goes back to the top.
- Anki notes do not get dictionary images or dictionary styles (`styles.css`). Yomitan adds both.

## Future plans

- Windows version?????????? (maybe). A portable `.exe` with Japanese OCR built in, so you do not need to install a Windows language pack.

To ask for something else, open an issue.

## Build from source

You need macOS 15 or later and the Command Line Tools with Swift 6 (`xcode-select --install`). Xcode is not necessary.

```sh
git clone https://github.com/tsanny/yomicchi.git
cd yomicchi
scripts/build-app.sh
open dist/Yomicchi.app
```

`scripts/build-app.sh` writes `dist/Yomicchi.app`. By default, the build has an ad-hoc signature, and macOS asks for Screen Recording again after each build. [CONTRIBUTING.md](CONTRIBUTING.md) explains how to keep the permission, and how to test without the permission and without Anki.

## Credits and license

Yomicchi is free software under the [GNU General Public License v3.0 or later](LICENSE). [NOTICE](NOTICE) lists the files that are ported from Yomitan. The app includes both files in `Yomicchi.app/Contents/Resources`.

Parts of Yomicchi are Swift translations of [Yomitan](https://github.com/yomidevs/yomitan): the deinflection rules, the furigana distribution, the structured content rendering, and the Anki marker behavior. Yomitan is copyright the Yomitan Authors and the Yomichan Authors, under GPL-3.0-or-later. Yomicchi is not affiliated with or endorsed by the Yomitan project.

The image at the top of this page shows Yomicchi over *吾輩は猫である* by Natsume Sōseki (public domain, from [Aozora Bunko](https://www.aozora.gr.jp/)), a still from [Sintel](https://durian.blender.org/) (© Blender Foundation, [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/)), [The Question](https://www.renpy.org/) from the Ren'Py SDK (MIT license), and Claude Monet's *Stacks of Wheat (Sunset, Snow Effect)* (public domain, Art Institute of Chicago) as the wallpaper.

Yomicchi does not include a dictionary. [JMdict](https://www.edrdg.org/wiki/index.php/JMdict-EDICT_Dictionary_Project) is made by the [Electronic Dictionary Research and Development Group](https://www.edrdg.org/) (EDRDG), and is available under the [Creative Commons Attribution-ShareAlike 4.0 license](https://www.edrdg.org/edrdg/licence.html).
