#!/bin/zsh
# Builds "Meeting Assistant.app" (a background app with no Dock icon) into meetcap/dist/.
# macOS grants mic and system-audio permission to this bundle itself, whatever terminal launches it.
#
# Signing: MEETCAP_SIGN_IDENTITY if set, else a valid "Developer ID Application" certificate, else "Apple Development",
# else ad-hoc. Developer ID comes first because releases use it: macOS then treats a local build and the installed
# release as the same app, and they share permissions.
# MEETCAP_SIGN_IDENTITY="Developer ID Application" (the release workflow) also gets Apple's timestamp, which
# notarization requires; local builds skip it, so they work offline.
# Permissions stick across rebuilds only with a real certificate; ad-hoc builds are asked again after each build.
set -euo pipefail
root=${0:A:h:h}
cd "$root"

swift build -c release
bin=$(swift build -c release --show-bin-path)/meetcap

app="$root/dist/Meeting Assistant.app"
# meetcap.app is its name until 2026-12-13; two copies with one bundle ID confuse macOS.
rm -rf "$app" "$root/dist/meetcap.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/meet"
cp Support/Info.plist "$app/Contents/Info.plist"
cp "$bin" "$app/Contents/MacOS/meetcap"
cp ../meet/meet ../meet/prompt.md scripts/meetcap-app.sh "$app/Contents/Resources/meet/"
cp ../LICENSE Support/AppIcon.icns "$app/Contents/Resources/"

find_identity() {
    security find-identity -v -p codesigning | grep "\"$1" | grep -v REVOKED | head -1 | awk '{print $2}' || true
}
identity=${MEETCAP_SIGN_IDENTITY:-$(find_identity "Developer ID Application")}
identity=${identity:-$(find_identity "Apple Development")}
if [[ -z $identity ]]; then
    echo "warning: no signing certificate; signing ad-hoc (mic permission resets on every build)" >&2
    identity=-
fi
timestamp=--timestamp=none
[[ $identity == "Developer ID"* ]] && timestamp=--timestamp
codesign --force --options runtime $timestamp \
    --entitlements Support/meetcap.entitlements --sign "$identity" "$app"
codesign --verify --strict "$app"
echo "built $app"
