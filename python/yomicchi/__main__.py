"""The `yomicchi` command: starts the Yomicchi.app that this package holds."""
import os
import plistlib
import subprocess
import sys

APP = os.path.join(os.path.dirname(os.path.abspath(__file__)), "Yomicchi.app")
USAGE = "usage: yomicchi [--app-path | --version]"


def main():
    args = sys.argv[1:]
    if sys.platform != "darwin":
        sys.exit("Yomicchi runs only on macOS 15 or later.")
    if args == ["--app-path"]:
        print(APP)
    elif args == ["--version"]:
        with open(os.path.join(APP, "Contents", "Info.plist"), "rb") as f:
            print(plistlib.load(f)["CFBundleShortVersionString"])
    elif args:
        sys.exit(USAGE)
    else:
        # `open` starts the app through Launch Services, so macOS asks for Screen Recording for Yomicchi, not for the terminal.
        subprocess.run(["open", APP], check=True)


if __name__ == "__main__":
    main()
