#!/usr/bin/env bash
# Prints release notes for a version, written by Claude from the commits since the previous tag, or the commit
# subjects if Claude doesn't answer. Used by `just bump`.
#   release/notes.sh <version> [previous version]
set -euo pipefail
version=$1 prev=${2:-}
log=$(git log ${prev:+"$prev..HEAD"} --no-merges --format='- %s')
prompt="Write release notes for version $version of Otto, a macOS command-line tool that transcribes
Teams and Slack calls on the Mac and lets Claude Code answer questions during them.
Commits since ${prev:-the beginning}:

$log

Output only a bullet list (- item), one line per bullet, past tense. Cover what users will notice and merge
related commits. Skip version bumps, CI and refactoring. Never use the word copilot."
# Without </dev/null, claude reads the answers piped into `just bump` as part of its prompt.
if notes=$(claude -p "$prompt" < /dev/null 2>/dev/null) && [ -n "$notes" ]; then
    printf '%s\n' "$notes"
else
    echo "Claude did not write notes; using the commit subjects" >&2
    printf '%s\n' "$log"
fi
