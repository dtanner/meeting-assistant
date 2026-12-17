#!/bin/zsh
# ABOUTME: Rebuilds Sources/CEchoCanceller/upstream, WebRTC's echo canceller, from its two official release archives.
# ABOUTME: --check compares the checked-in copy with the archives instead, and fails on any difference.
#
# upstream/MANIFEST lists the files: the echo canceller, what it compiles against, and the licenses. They are copied
# unmodified. To update, change the versions and checksums here, adjust MANIFEST until `just test` links, and run this.
set -euo pipefail
webrtc=webrtc-audio-processing-2.1
webrtc_url=https://freedesktop.org/software/pulseaudio/webrtc-audio-processing/$webrtc.tar.xz
webrtc_sha=ae9302824b2038d394f10213cab05312c564a038434269f11dbf68f511f9f9fe
# The release that webrtc-audio-processing pins in subprojects/abseil-cpp.wrap.
abseil=abseil-cpp-20240722.0
abseil_url=https://github.com/abseil/abseil-cpp/releases/download/20240722.0/$abseil.tar.gz
abseil_sha=f50e5ac311a81382da7fa75b97310e4b9006474f9560ac46f54a9967f07d4ae3

check=
case ${1:-} in
--check) check=1 ;;
"") ;;
*) echo "usage: ${0:t} [--check]" >&2; exit 2 ;;
esac

upstream=${0:A:h:h}/Sources/CEchoCanceller/upstream
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fetch() {
    curl -fsSL --retry 3 -o "$work/$1" "$2"
    echo "$3  $work/$1" | shasum -a 256 -c - >/dev/null || { echo "$2 does not have the expected checksum" >&2; exit 1; }
    mkdir "$work/$4"
    tar -xf "$work/$1" -C "$work/$4" --strip-components 1
}
fetch webrtc.tar.xz $webrtc_url $webrtc_sha webrtc-audio-processing
fetch abseil.tar.gz $abseil_url $abseil_sha abseil-cpp

mkdir "$work/out"
cp "$upstream/MANIFEST" "$upstream/README.md" "$work/out/"
while read -r file; do
    mkdir -p "$work/out/${file:h}"
    cp "$work/$file" "$work/out/$file"
done < "$upstream/MANIFEST"

if [[ -n $check ]]; then
    diff -r "$work/out" "$upstream" || { echo "upstream/ differs from the releases" >&2; exit 1; }
    echo "upstream/ matches $webrtc and $abseil"
else
    rm -rf "$upstream"
    cp -R "$work/out" "$upstream"
    echo "copied $(wc -l < "$upstream/MANIFEST" | tr -d ' ') files from $webrtc and $abseil"
fi
