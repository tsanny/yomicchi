#!/usr/bin/env python3
"""Builds the PyPI wheel: the signed Yomicchi.app plus the `yomicchi` launcher, for macOS 15 and later only.

Usage: scripts/build-wheel.py <Yomicchi.app> <out dir>
The version comes from the app's Info.plist. A version that is not plain X.Y.Z (a dev build) becomes X.Y.Z.dev0.
Standard library only, and the same input gives the same wheel.
"""
import base64
import hashlib
import os
import plistlib
import re
import sys
import zipfile

TAG = "py3-none-macosx_15_0_universal2"
STAMP = (1980, 1, 1, 0, 0, 0)  # fixed, so rebuilds are byte-identical


def main(app, out):
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    with open(os.path.join(app, "Contents", "Info.plist"), "rb") as f:
        raw = plistlib.load(f)["CFBundleShortVersionString"]
    base = re.match(r"\d+\.\d+\.\d+", raw)
    if not base:
        sys.exit(f"cannot read a version from {raw!r}")
    version = raw if base.group() == raw else base.group() + ".dev0"
    info = f"yomicchi-{version}.dist-info"

    files = {}  # path in the wheel -> (bytes, executable)
    for name in ("__init__.py", "__main__.py"):
        files[f"yomicchi/{name}"] = (read(os.path.join(root, "python", "yomicchi", name)), False)
    parent = os.path.dirname(os.path.abspath(app))
    for top, dirs, names in os.walk(app):
        dirs.sort()
        for name in sorted(names):
            path = os.path.join(top, name)
            if os.path.islink(path):
                sys.exit(f"symlinks are not supported in the wheel: {path}")
            rel = os.path.relpath(path, parent).replace(os.sep, "/")
            files[f"yomicchi/{rel}"] = (read(path), os.access(path, os.X_OK))

    description = read(os.path.join(root, "python", "README.md")).decode()
    files[f"{info}/METADATA"] = ((
        "Metadata-Version: 2.1\n"
        "Name: yomicchi\n"
        f"Version: {version}\n"
        "Summary: Yomitan-style popup dictionary for your whole Mac: hold Shift over Japanese text in any app.\n"
        "License: GPL-3.0-or-later\n"
        "Project-URL: Source, https://github.com/tsanny/yomicchi\n"
        "Classifier: Environment :: MacOS X\n"
        "Classifier: License :: OSI Approved :: GNU General Public License v3 or later (GPLv3+)\n"
        "Classifier: Natural Language :: Japanese\n"
        "Classifier: Operating System :: MacOS\n"
        "Classifier: Topic :: Education\n"
        "Requires-Python: >=3.8\n"
        "Description-Content-Type: text/markdown\n"
        "\n" + description).encode(), False)
    files[f"{info}/WHEEL"] = (
        f"Wheel-Version: 1.0\nGenerator: scripts/build-wheel.py\nRoot-Is-Purelib: false\nTag: {TAG}\n".encode(), False)
    files[f"{info}/entry_points.txt"] = (b"[console_scripts]\nyomicchi = yomicchi.__main__:main\n", False)
    for name in ("LICENSE", "NOTICE"):
        files[f"{info}/{name}"] = (read(os.path.join(root, name)), False)

    record = "".join(f"{path},sha256={digest(data)},{len(data)}\n" for path, (data, _) in files.items())
    files[f"{info}/RECORD"] = ((record + f"{info}/RECORD,,\n").encode(), False)

    os.makedirs(out, exist_ok=True)
    wheel = os.path.join(out, f"yomicchi-{version}-{TAG}.whl")
    with zipfile.ZipFile(wheel, "w", zipfile.ZIP_DEFLATED) as z:
        for path, (data, executable) in files.items():
            entry = zipfile.ZipInfo(path, STAMP)
            entry.external_attr = (0o100755 if executable else 0o100644) << 16
            entry.compress_type = zipfile.ZIP_DEFLATED
            z.writestr(entry, data)
    print(wheel)


def read(path):
    with open(path, "rb") as f:
        return f.read()


def digest(data):
    return base64.urlsafe_b64encode(hashlib.sha256(data).digest()).rstrip(b"=").decode()


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__.strip().splitlines()[2])
    main(sys.argv[1], sys.argv[2])
