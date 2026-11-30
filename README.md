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
