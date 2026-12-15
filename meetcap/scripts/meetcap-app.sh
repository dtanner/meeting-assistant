#!/bin/zsh
# Runs "Otto.app" in the background against a folder.
#   meetcap-app.sh start <dir> [listen options...]   writes <dir>/transcript.txt, meetcap.log, meetcap.pid
#   meetcap-app.sh stop <dir>                        SIGTERM; meetcap writes the line in progress and exits
#   meetcap-app.sh status <dir>
set -euo pipefail
# Inside the installed app this script sits in "Otto.app/Contents/Resources/otto"; in a checkout, in meetcap/scripts.
here=${0:A:h}
if [[ $here == *.app/Contents/Resources/otto ]]; then app=${here:h:h:h}; else app="${here:h}/dist/Otto.app"; fi

usage() { echo "usage: ${0:t} start|stop|status <dir> [listen options...]" >&2; exit 2; }
(( $# >= 2 )) || usage
cmd=$1 dir=${2:A}
shift 2
pidfile=$dir/meetcap.pid log=$dir/meetcap.log

running() { [[ -f $pidfile ]] && kill -0 $(<$pidfile) 2>/dev/null }

case $cmd in
start)
    [[ -d $app ]] || { echo "no $app; run scripts/build-app.sh" >&2; exit 1; }
    running && { echo "already running (pid $(<$pidfile))" >&2; exit 1; }
    mkdir -p "$dir"
    rm -f "$pidfile"
    : >"$log"
    # meetcap logs its pid first thing, long before it writes the pid file: a first run downloads models for minutes.
    launched() { grep -m1 -oE '^\[starting, pid [0-9]+\]' "$log" | grep -oE '[0-9]+' || true }
    stop_launched() {
        local pid= i
        for i in {1..30}; do pid=$(launched); [[ -n $pid ]] && break; sleep 0.1; done
        [[ -n $pid ]] || return 0
        kill -TERM $pid 2>/dev/null || return 0
        for i in {1..100}; do kill -0 $pid 2>/dev/null || return 0; sleep 0.1; done
        kill -KILL $pid 2>/dev/null || true
    }
    # Capture launched by open(1) is not this script's child, so it outlives an interrupted start unless stopped here.
    trap 'stop_launched; print >&2; echo "interrupted; stopped capture" >&2; exit 130' INT TERM HUP
    # open(1) gives the app its own launch, so macOS asks for permission on the app's behalf.
    # Its working directory is /, so every path passed in must be absolute.
    if ! open -n -g --stdout "$log" --stderr "$log" "$app" --args \
        listen --out "$dir/transcript.txt" --pid-file "$pidfile" "$@"; then
        # macOS opens the log before the app runs, so there is nobody it could ask for access, and open(1) says only -10810.
        if [[ $dir == */Library/CloudStorage/* || $dir == */Library/Mobile\ Documents/* ]]; then
            echo "macOS does not let Otto record into a cloud-synced folder: $dir" >&2
            echo "Set meetingsDir in ~/.config/otto/config.json, or MEET_ROOT, to a folder outside it." >&2
        else
            echo "macOS could not open $app to record into $dir" >&2
            echo "If that is a protected folder, such as Documents, try another one. Otherwise open the app from Finder, which may say why." >&2
        fi
        exit 1
    fi
    show() {
        local text=${1#\[setup\] }
        if [[ -t 1 && $shown == downloaded* ]]; then
            [[ $text == downloaded* ]] && print -n "\r\e[K" || print
        fi
        if [[ -t 1 && $text == downloaded* ]]; then print -n "$text"; else print "$text"; fi
        shown=$text
    }
    end_line() { [[ -t 1 && $shown == downloaded* ]] && print || true }
    give_up() { stop_launched; end_line; echo "$1" >&2; exit 1 }
    shown= seen=0 size=0 moved=$SECONDS
    while ! running; do
        if grep -qE '^(error|microphone access)' "$log"; then stop_launched; cat "$log" >&2; exit 1; fi
        pid=$(launched)
        [[ -n $pid ]] && ! kill -0 $pid 2>/dev/null && give_up "capture exited while starting; see $log"
        [[ -z $pid ]] && (( SECONDS - moved > 30 )) && give_up "capture did not launch within 30 s; see $log"
        # Progress, one line per step. In a terminal the download count overwrites itself.
        count=$(grep -c '^\[setup\]' "$log" || true)
        if (( count > seen )); then
            for line in "${(@f)$(grep '^\[setup\]' "$log" | tail -n +$((seen + 1)))}"; do show "$line"; done
            seen=$count
        fi
        # No time limit while the log moves; a download can take minutes. A permission dialog waits for its answer.
        (( $(stat -f %z "$log") != size )) && { size=$(stat -f %z "$log"); moved=$SECONDS }
        if (( SECONDS - moved > 120 )) && [[ $shown != *"microphone access"* ]]; then
            give_up "capture made no progress for 2 minutes and was stopped; see $log"
        fi
        sleep 0.1
    done
    end_line
    echo "listening (pid $(<$pidfile)) → $dir/transcript.txt"
    ;;
stop)
    running || { echo "not running" >&2; rm -f "$pidfile"; exit 0; }
    pid=$(<$pidfile)
    kill -TERM $pid
    for _ in {1..100}; do kill -0 $pid 2>/dev/null || { echo "stopped"; exit 0; }; sleep 0.1; done
    echo "meetcap (pid $pid) did not exit within 10 s" >&2
    exit 1
    ;;
status)
    if running; then echo "running (pid $(<$pidfile))"; else echo "not running"; exit 1; fi
    ;;
*) usage ;;
esac
