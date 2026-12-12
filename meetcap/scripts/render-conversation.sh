#!/bin/zsh
# Renders samples/conversation.txt (voice|pause|text per line) into samples/conversation.wav, 16 kHz mono,
# and samples/conversation.truth (start end voice per turn) for checking diarization.
set -euo pipefail
cd "${0:A:h}/../samples"
tmp=$(mktemp -d)
trap 'rm -rf $tmp' EXIT
parts=()
t=0
: > conversation.truth
i=0
grep -v '^#' conversation.txt | while IFS='|' read -r voice pause text; do
  i=$((i + 1))
  say -v "$voice" -o "$tmp/$i.aiff" "$text"
  sox "$tmp/$i.aiff" -r 16000 -c 1 -b 16 "$tmp/$i.wav"
  sox -n -r 16000 -c 1 -b 16 "$tmp/$i-gap.wav" trim 0 "$pause"
  d=$(soxi -D "$tmp/$i.wav")
  printf '%.2f %.2f %s\n' "$t" "$((t + d))" "$voice" >> conversation.truth
  t=$((t + d + pause))
  parts+=("$tmp/$i.wav" "$tmp/$i-gap.wav")
done
sox "${parts[@]}" conversation.wav
echo "conversation.wav: $(soxi -D conversation.wav) s"
