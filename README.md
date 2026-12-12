# Meeting Assistant

Live meeting assistant for Teams and Slack huddles. Audio and transcription stay on the Mac. See `docs/PLAN.md` for the design and build status; full install and usage notes come in Phase 6.

## Running a meeting

Build once with `meetcap/scripts/build-app.sh`, and put `meet` on your PATH: `ln -s "$PWD/meet/meet" ~/.local/bin/meet`.

- `meet start "purpose"` records into a new folder under `~/Meetings` and opens Claude in this terminal. `--model` overrides the default model
- `meet stop`, from another terminal, ends the recording and waits for `summary.md`
- `meet resume` reopens Claude if you closed it while recording

Claude answers asks, keeps `notes.md`, and asks for approval before anything outside the meeting folder. To name a speaker, say "Hey Otto, that was Priya".

## Call audio

`meetcap listen` transcribes two streams into one `transcript.txt`:

- `Dan:` lines from the microphone
- `Speaker 1:`, `Speaker 2:`, … lines from Teams and Slack, captured with a Core Audio process tap (macOS 14.4+) and split by speaker with on-device diarization (Sortformer, up to 4 speakers). No virtual audio device and no change to the output device are needed. `--no-diarize` labels all call lines `Call:` instead

The first run asks to allow meetcap under System Settings > Privacy & Security > Screen & System Audio Recording (System Audio Recording Only). Without it the tap hears silence, and meetcap logs a warning when a tapped app is playing but nothing comes through.

Speaker names for Slack huddles come from the huddle window: while someone talks, Slack highlights their tile, and meetcap matches that to `Speaker N` and writes the name to `speakers.json` next to the transcript. This needs System Settings > Privacy & Security > Accessibility for meetcap. Keep the huddle open in its own window. `--no-names` turns it off; `meetcap huddle --watch 15` shows what meetcap can read.

`meetcap processes` lists every app Core Audio sees as an audio client, with bundle IDs. Use it to check the IDs on a new machine or a new build of Teams, and pass them with `--call-apps` (a bundle ID also matches its helpers, such as `com.tinyspeck.slackmacgap.helper`).

Speakers work: echo cancellation (Apple voice processing on the mic) removes whatever the Mac plays, the call included, from the mic signal before transcription, and keeps your voice when you talk over the call. `--no-echo-cancel` turns it off. As a backstop, meetcap also drops a mic line when most of its words match call speech from the same moment (`--keep-bleed` turns this off).

### Fallback: BlackHole

If the process tap does not work (an older macOS, or a Teams build whose audio comes from a process the tap cannot see), route call audio through [BlackHole](https://github.com/ExistentialAudio/BlackHole) instead:

1. Install BlackHole 2ch (`brew install blackhole-2ch`).
2. In Audio MIDI Setup, create a Multi-Output Device with your headphones or speakers plus BlackHole 2ch, and pick it as the call app's speaker (or the system output).
3. Capture BlackHole 2ch as the call stream. meetcap does not read an input device other than the default mic yet; adding a `--call-device` option is the work this fallback needs.

Drawbacks: the Multi-Output Device disables the system volume keys, and every app routed to it is captured, not only the call.

## Asking Claude

While the mic is captured, `meetcap listen` writes events to `asks.txt` next to the transcript:

- Press `ctrl+opt+o`, wait for the sound, and say the instruction. A lower sound means nothing was heard
- Or say "Hey Otto, …". "Hey Otto" alone plays the same sound and takes the next thing you say
- Every 10 minutes a notes tick is written, if anything was said

Settings are in `~/.config/meeting-assistant/config.json`; every key is optional, and `meetcap config` prints the ones in effect.
