#!/bin/zsh
# Packs "Meeting Assistant.app" into meetcap/dist/meeting-assistant-<version>.dmg and prints the path.
set -euo pipefail
root=${0:A:h:h}
app="$root/meetcap/dist/Meeting Assistant.app"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")
dmg=$root/meetcap/dist/meeting-assistant-$version.dmg
staging=$(mktemp -d)
trap 'rm -rf "$staging"' EXIT
ditto "$app" "$staging/Meeting Assistant.app"
ln -s /Applications "$staging/Applications"
hdiutil create -quiet -volname "Meeting Assistant" -srcfolder "$staging" -ov -format UDZO "$dmg"
echo "$dmg"
