#!/bin/zsh
# Packs "Otto.app" into meetcap/dist/otto-<version>.dmg and prints the path.
set -euo pipefail
root=${0:A:h:h}
app="$root/meetcap/dist/Otto.app"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")
dmg=$root/meetcap/dist/otto-$version.dmg
staging=$(mktemp -d)
trap 'rm -rf "$staging"' EXIT
ditto "$app" "$staging/Otto.app"
ln -s /Applications "$staging/Applications"
hdiutil create -quiet -volname "Otto" -srcfolder "$staging" -ov -format UDZO "$dmg"
echo "$dmg"
