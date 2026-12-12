#!/bin/zsh
# Builds meetcap.app (a background app with no Dock icon) into meetcap/dist/.
# macOS grants mic and system-audio permission to this bundle itself, whatever terminal launches it.
#
# Signing: MEETCAP_SIGN_IDENTITY if set, else the first valid "Apple Development" certificate, else ad-hoc.
# A "Developer ID Application" identity also gets Apple's timestamp, which notarization requires.
# Permissions stick across rebuilds only with a real certificate; ad-hoc builds are asked again after each build.
set -euo pipefail
root=${0:A:h:h}
cd "$root"

swift build -c release
bin=$(swift build -c release --show-bin-path)/meetcap

app=$root/dist/meetcap.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/meet"
cp Support/Info.plist "$app/Contents/Info.plist"
cp "$bin" "$app/Contents/MacOS/meetcap"
cp ../meet/meet ../meet/prompt.md scripts/meetcap-app.sh "$app/Contents/Resources/meet/"
cp ../LICENSE "$app/Contents/Resources/"

identity=${MEETCAP_SIGN_IDENTITY:-$(security find-identity -v -p codesigning \
    | grep '"Apple Development' | grep -v REVOKED | head -1 | awk '{print $2}' || true)}
if [[ -z $identity ]]; then
    echo "warning: no Apple Development certificate; signing ad-hoc (mic permission resets on every build)" >&2
    identity=-
fi
timestamp=--timestamp=none
[[ $identity == "Developer ID"* ]] && timestamp=--timestamp
codesign --force --options runtime $timestamp \
    --entitlements Support/meetcap.entitlements --sign "$identity" "$app"
codesign --verify --strict "$app"
echo "built $app"
