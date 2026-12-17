#!/usr/bin/env bash
# Sets the app's version in Info.plist. Runs on macOS and Linux, which has no PlistBuddy.
#   release/set-version.sh <version>
set -euo pipefail
plist="$(dirname "$0")/../meetcap/Support/Info.plist"
python3 - "$plist" "$1" <<'PY'
import pathlib, re, sys
path, version = pathlib.Path(sys.argv[1]), sys.argv[2]
text = path.read_text()
for key in ("CFBundleShortVersionString", "CFBundleVersion"):
    text, count = re.subn(rf"(<key>{key}</key>\s*<string>)[^<]*(</string>)", rf"\g<1>{version}\g<2>", text)
    if count != 1:
        sys.exit(f"{path}: expected one {key}, found {count}")
path.write_text(text)
PY
