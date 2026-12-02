# Yomicchi

Hold Shift over Japanese text anywhere on your Mac and look it up in your Yomitan dictionaries. Add the word to Anki in one click. Free and open source.

This package holds the macOS app. It needs macOS 15 or later.

```sh
pipx install yomicchi    # or: uv tool install yomicchi
yomicchi
```

`yomicchi` starts the app. The first scan asks for the Screen Recording permission for Yomicchi itself, not for your terminal.

- `yomicchi --version` prints the app version.
- `yomicchi --app-path` prints where the app is, for example to add it to **System Settings > General > Login Items**.
- `pipx upgrade yomicchi` updates it.

It is the same notarized app as the download on the releases page, built by GitHub Actions from the source code.

Setup, privacy details, Anki and dictionaries: https://github.com/tsanny/yomicchi
