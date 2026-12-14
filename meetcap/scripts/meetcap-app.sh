#!/bin/zsh
# Runs "Meeting Assistant.app" in the background against a folder.
#   meetcap-app.sh start <dir> [listen options...]   writes <dir>/transcript.txt, meetcap.log, meetcap.pid
#   meetcap-app.sh stop <dir>                        SIGTERM; meetcap writes the line in progress and exits
#   meetcap-app.sh status <dir>
set -euo pipefail
# Inside the installed app this script sits in "Meeting Assistant.app/Contents/Resources/meet"; in a checkout, in meetcap/scripts.
here=${0:A:h}
if [[ $here == *.app/Contents/Resources/meet ]]; then app=${here:h:h:h}; else app="${here:h}/dist/Meeting Assistant.app"; fi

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
    # open(1) gives the app its own launch, so macOS asks for permission on the app's behalf.
    # Its working directory is /, so every path passed in must be absolute.
    open -n -g --stdout "$log" --stderr "$log" "$app" --args \
        listen --out "$dir/transcript.txt" --pid-file "$pidfile" "$@"
    for _ in {1..600}; do
        running && { echo "listening (pid $(<$pidfile)) → $dir/transcript.txt"; exit 0; }
        if grep -qE '^(error|microphone access)' "$log" 2>/dev/null; then cat "$log" >&2; exit 1; fi
        sleep 0.1
    done
    echo "meetcap did not start within 60 s; see $log" >&2
    exit 1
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
