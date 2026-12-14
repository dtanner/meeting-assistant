#!/bin/zsh
# Echo-cancellation test that needs no second person. The fake call (samples/conversation.wav) plays through the
# default output while "Dan" talks over it; Dan: lines must hold only samples/echo-script.txt.
#   echo-test.sh [--robot <output device>] [--huddle] [meetcap listen options...]
#     default    prints each line when it is time for you to read it aloud
#     --robot    a synthetic voice says the lines on another output device, e.g. "MacBook Pro Speakers"
#     --huddle   require Slack to be using the mic (start a huddle alone first)
# The text-based bleed filter is off, so this tests the echo canceller alone.
set -euo pipefail
zmodload zsh/datetime
root=${0:A:h:h}
samples=$root/samples
robot= huddle=
while (( $# )); do
    case $1 in
    --robot) robot=$2; shift 2 ;;
    --huddle) huddle=1; shift ;;
    *) break ;;
    esac
done

[[ -f $samples/conversation.wav ]] || "$root/scripts/render-conversation.sh"
slack_on_mic() { "$root/dist/Meeting Assistant.app/Contents/MacOS/meetcap" processes | grep -i slack | grep -i record >/dev/null }
if [[ -n $huddle ]]; then
    slack_on_mic || {
        echo "Slack is not using the mic. Start a huddle (unmuted) and run this again." >&2; exit 1; }
    echo "Slack is using the mic."
fi

dir=$root/.build/echo-test/$(strftime %Y%m%d-%H%M%S $EPOCHSECONDS)
mkdir -p "$dir"
player=
cleanup() {
    [[ -n $player ]] && kill $player 2>/dev/null || true
    "$root/scripts/meetcap-app.sh" stop "$dir" >/dev/null 2>&1 || true
}
trap cleanup EXIT
trap 'exit 130' INT TERM

times=() lines=() dropped=()
grep -v '^#' "$samples/echo-script.txt" | while IFS='|' read -r t text; do times+=($t); lines+=("$text"); done
if [[ -n $robot ]]; then
    for i in {1..$#lines}; do
        say -v Fred -o "$dir/$i.aiff" "$lines[i]"
        sox "$dir/$i.aiff" -r 48000 -c 2 "$dir/$i.wav"
    done
fi

echo "Starting meetcap..."
"$root/scripts/meetcap-app.sh" start "$dir" --call-apps afplay,com.tinyspeck.slackmacgap --keep-bleed --speaker Dan "$@"
if [[ -z $robot ]]; then
    echo "\nA conversation will play for 55 s. Each time a line appears, read it aloud over the voices.\n"
    for n in 3 2 1; do echo "$n..."; sleep 1; done
fi
sleep 2
afplay "$samples/conversation.wav" &
player=$!
begin=$EPOCHREALTIME
for i in {1..$#lines}; do
    wait_s=$(( times[i] - (EPOCHREALTIME - begin) ))
    (( wait_s > 0 )) && sleep $wait_s
    echo "  >>> $lines[i]"
    if [[ -n $huddle ]] && ! slack_on_mic; then dropped+=("${times[i]}s"); fi
    if [[ -n $robot ]]; then sox -q "$dir/$i.wav" -t coreaudio "$robot"; fi
done
wait $player || true
player=
if [[ -n $huddle ]] && ! slack_on_mic; then dropped+=(end); fi
sleep 4
"$root/scripts/meetcap-app.sh" stop "$dir"
python3 "$root/scripts/echo-score.py" "$dir/transcript.txt" "$samples/echo-script.txt" "$samples/conversation.txt" | tee "$dir/result.txt"
if [[ -n $huddle ]]; then
    if (( $#dropped )); then
        echo "INVALID: Slack was not using the mic at: $dropped" | tee -a "$dir/result.txt"
    else
        echo "Slack used the mic throughout." | tee -a "$dir/result.txt"
    fi
fi
echo "results: $dir"
