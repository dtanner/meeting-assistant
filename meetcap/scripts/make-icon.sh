#!/bin/zsh
# Redraws Support/AppIcon.icns from Support/icon/*.svg. Run it after changing a drawing, and commit the result.
# icon-small.svg has a bigger nib and thicker bars, for 32 and 64 pixels; icon-tiny.svg has one slit, for 16. Needs Google Chrome to render.
set -euo pipefail
root=${0:A:h:h}
chrome="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/AppIcon.iconset"

# Chrome can't make a window as small as an icon, so it draws at 1024 and sips scales down.
for name in icon icon-small icon-tiny; do
    { echo '<!doctype html><style>body{margin:0}svg{display:block;width:1024px;height:1024px}</style>'
      cat "$root/Support/icon/$name.svg"; } > "$work/$name.html"
    "$chrome" --headless --disable-gpu --user-data-dir="$work/profile" --force-device-scale-factor=1 \
        --default-background-color=00000000 --window-size=1024,1024 \
        --screenshot="$work/$name.png" "file://$work/$name.html" 2>/dev/null
done

for size in 16 32 128 256 512; do
    for scale in 1 2; do
        pixels=$((size * scale))
        source=icon; (( pixels <= 64 )) && source=icon-small
        (( pixels == 16 )) && source=icon-tiny
        suffix=; (( scale == 2 )) && suffix=@2x
        sips -z $pixels $pixels "$work/$source.png" \
            --out "$work/AppIcon.iconset/icon_${size}x${size}$suffix.png" >/dev/null
    done
done
iconutil -c icns "$work/AppIcon.iconset" -o "$root/Support/AppIcon.icns"
echo "wrote $root/Support/AppIcon.icns"
