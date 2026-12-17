# Otto — Build Plan

Live meeting assistant for Teams and Slack huddles. Audio and transcription stay on the Mac. Claude only sees transcript text, and only when triggered.

Status: design decided 2026-12-10. Phase 0 done 2026-12-10. Phase 1 done 2026-12-10. Phase 2 done 2026-12-11 (Teams call test moved to Phase 7). Phase 3 diarization code done 2026-12-11; needs a real multi-person call.

## Decisions

| Topic | Decision |
|---|---|
| Name | Otto: `Otto.app`, the `otto` command, repo `dtanner/otto`, cask `otto`, config `~/.config/otto`. Until 2026-12-15 (version 0.5.0) it was Meeting Assistant, `meet`, `dtanner/meeting-assistant`, cask `meeting-assistant`, `~/.config/meeting-assistant`; notes below written before then use those names. The bundle IDs stay `com.dantanner.meetcap` and `com.dantanner.meetcap.menu` so permissions carry over; the internal `meetcap` binary, `meetingsmenu` target and `MEET_ROOT`/`MEET_DIR` keep their names. The first run moves the old config folder; `cask_renames.json` in the tap moves Homebrew installs (decided 2026-12-15) |
| Call apps | Teams desktop app (`com.microsoft.teams2`) and Slack desktop app (`com.tinyspeck.slackmacgap`); verify bundle IDs in Phase 2 |
| Audio capture | Mic and call audio stay separate streams. Mic = AVAudioEngine. Call audio = Core Audio process tap (macOS 14.4+, `CATapDescription`) on the Teams/Slack processes. BlackHole is a documented fallback only |
| ASR | FluidAudio: streaming Parakeet + EOU model for utterance boundaries; Silero VAD |
| Speakers | Mic lines are always `Dan`. Diarization (Sortformer streaming) runs only on call audio → `Speaker 1/2/...`. Names come automatically from the call app's window: while a `Speaker N` segment is voiced, meetcap reads the app's active-speaker highlight through macOS Accessibility and votes `Speaker N` → name into `speakers.json` (decided 2026-12-11, replacing manual-only mapping). Dan names people by reference, never by number, since he cannot see which number is whom: "Hey Otto, that was Priya" (the most recent call speaker before the ask), "the one who talked about the backfill is Priya" (Claude finds the line), "that wasn't Marcus, it was Priya" (correction). Claude resolves the reference against the transcript and writes `speakers.json`. These names override automatic ones and cover speakers the window cannot identify (wording changed 2026-12-11) |
| Triggers | (1) Global hotkey = "mark + listen": a sound plays, then the next mic utterance becomes the instruction to Claude. (2) Wake phrase on the mic stream only, configurable list, default `Hey Otto` (fuzzy match: ASR may write "Auto", "Oddo") |
| Periodic notes | Every 10 min, a NOTES tick asks Claude to update `notes.md` (decisions, action items, open questions) |
| Output | Live answers in the Claude Code terminal. Finished summaries also in the menu bar app (decided 2026-12-14, before that terminal only) |
| Summary format | `summary.md` and `notes.md` stay Markdown; the menu bar app turns them into HTML only to show them. Every meeting gets the same look, old ones included, and the files paste into Slack or Jira and go back to Claude as they are (decided 2026-12-14) |
| Repo context | A meeting is about the folder given with `--folder`, else the git repo `meet start` runs in. Claude runs in that folder, with its `CLAUDE.md`, skills, agents, MCP servers, hooks and permission rules; the model and auto mode stay Otto's, and the meeting files stay in the meeting folder. The cost: a rule in the folder can let an action run without a prompt in a session that hears other people, and only the prompt tells Claude to have it confirmed first. Without a folder, Claude runs in the meeting folder (decided 2026-12-16, proposed by Ted and approved by Dan with pull request 12; from 2026-12-14 it was `--add-dir` from the meeting folder, to keep the folder's permissions and hooks out) |
| Starting from the menu | Start Meeting in the menu bar app offers No Folder, the saved `folders` of the config file, up to 8 recent folders, and Choose Folder…, which can also save one. Recent folders come from past meetings, newest first, then from Claude Code's `history.jsonl` by number of sessions in 30 days, so the list is useful before the first meeting (recent folders decided 2026-12-16, proposed by Ted and approved by Dan with pull request 12). It is always called a folder, never a project. It runs `meet open`, which opens a terminal with `meet start`. The terminal is a command in the config file, not one the code knows; Terminal is the default and the fallback (decided 2026-12-14) |
| Recording indicator | While a meeting is recorded, the menu bar icon is a white bubble and the time so far on a red block, without animation (decided 2026-12-16 by Dan and Ted, from mockups). Starting a meeting opens the menu bar app if it isn't running, without taking focus, so that terminal users see it too (proposed by Ted and approved by Dan 2026-12-16 with pull request 15) |
| Packaging | `meetcap` ships as a background app bundle (`Otto.app`, no Dock icon; named `meetcap.app` until 2026-12-13 and `Meeting Assistant.app` until 2026-12-15, bundle ID still `com.dantanner.meetcap` so permissions carry over) that `otto start` launches, so macOS grants mic and system-audio permission to the app itself, whatever terminal runs `otto` (decided 2026-12-10, after Montty without the audio-input entitlement blocked the mic). The plain binary stays for development and file tests |
| Distribution | Public repo `dtanner/otto`, MIT. `just bump` tags a version; GitHub Actions signs with Developer ID, notarizes, publishes a DMG and updates the cask in the shared tap `dtanner/homebrew-tap`. No unsigned releases. `otto` ships inside the app (decided 2026-12-11) |
| Launch | `otto start "purpose" [--model ...]` creates the meeting folder, starts capture, opens an interactive Claude Code session that monitors `asks.txt`. Ending it (decided 2026-12-13): tell Claude to end the meeting, which runs `otto stop --no-wait`; or quit Claude, and `otto` asks whether to end it (Enter = yes) and has Claude write the summary in a one-off run; closing the terminal window ends it too. `otto stop` from another terminal still works. `/otto` is the other way in, see Attaching a session |
| Attaching a session | A meeting is a recording plus its folder; Claude sessions attach to it. `/otto [purpose]` in any Claude Code session starts recording if needed and attaches that session, which keeps its own directory, context, model, permissions and hooks. One session at a time is the responder: it answers asks and writes the notes and summary, and the last to attach wins. Quitting a session attached with `/otto` keeps recording (decided 2026-12-15, issue #5) |
| Model | Default Opus 5.5 (`claude-opus-5-5`), since Sonnet 5.5 was too weak for conversation in the session (decided 2026-12-15, issue #6; was Sonnet 5.5). Long looks through code go to a subagent so the session stays free for asks. `--model` overrides the default |
| Claude permissions | Auto mode with an allow list (Otto's commands, `notes.md`/`summary.md`, web search, subagents); the auto-mode classifier decides the rest. Manual mode was too strict (decided 2026-12-15, issue #7; was manual mode with per-action approval). External actions (Slack/Jira via MCP) only when Dan asks |
| Storage | `~/Meetings/YYYY-MM-DD-HHMM-<slug>/`; the folder is `meetingsDir` in the config file, default `~/Meetings`, read by `otto` and the menu bar app, with `MEET_ROOT` as an override for tests (decided 2026-12-14, issue #4). Keep `summary.md` and `notes.md`. Purge raw `transcript.txt` and `asks.txt` after 7 days |
| Past meetings | Three layers (design reviewed by Dan and Ted, 2026-12-16): each meeting folder stores facts (`items.json` written by Claude at the end with a fixed schema, `meeting.json` with start, end and participants); `otto list`, `search`, `show`, `items`, `item` answer queries with no LLM and take `--json`; skills apply judgement on top. Search is literal grep, no embeddings. Item status (done, dropped, ticket) lives in `.otto/items.json` in the meetings folder, per user, best effort, never shared. The purge window stays as it is; people raise `retentionDays` if they want transcripts searchable longer. Recaps include a meeting still being recorded, from its `notes.md`. The skill is `/otto-recall` (named 2026-12-16), a separate read-only skill that both answers questions and makes the HTML recap, and `otto skill install` installs it with `/otto` |
| Consent | No tooling; Dan handles it |
| Billing | Personal dev: Claude Pro subscription (watch usage limits). Work: Console/API billing, budget < ~$200/mo |
| Config | `~/.config/otto/config.json` (wake phrases, hotkey, app bundle IDs, notes interval, retention days, default model) |

## Architecture

```
meetcap (Swift CLI, runs in background)
  mic stream ──► VAD ► Parakeet streaming + EOU ──► "Dan" lines
  call tap   ──► VAD ► Parakeet streaming + EOU ─┬► "Speaker N" lines
                └► Sortformer diarization ───────┘
  writes:  transcript.txt   [12:03:41] Speaker 2: ...   (every line, Claude doesn't watch this file)
           asks.txt         one JSON line per event      (Claude Code watches this file)
  events:  {"type":"ask","source":"hotkey|wake","text":"...","ts":"..."}
           {"type":"notes","ts":"..."}       every 10 min
           {"type":"stop","ts":"..."}        from `otto stop`

otto (CLI)
  start → mkdir meeting folder, purge old raw files, launch meetcap, launch `claude` with meeting prompt
  stop  → append stop event, wait for summary.md, stop meetcap
  tail  → print the last N minutes of transcript (what Claude calls on each ask)

Claude Code session (cwd = meeting folder)
  Monitor: otto watch (each asks.txt event once)
  on ask:   `otto tail --minutes 3` + notes.md + speakers.json → short answer in the terminal
  on notes: update notes.md from transcript since last tick
  on stop:  write summary.md
  hard question → Opus 5.5 subagent
```

## Phases

Each phase ends with a working, testable state and a commit.

### Phase 0: Scaffold and batch hello-world
- [x] `git init`, `.gitignore` (exclude `.build/`, audio, transcripts)
- [x] SwiftPM package `meetcap` with FluidAudio dependency; confirm it builds on Swift 6.4 / macOS 26
- [x] Record a sample WAV (a short real or test call); batch-transcribe it with Parakeet; models download and cache
- [x] Note the model cache location and first-run download size
- **Done when:** `swift run meetcap transcribe sample.wav` prints accurate text

Phase 0 results (2026-12-10, M3 Pro, macOS 26.6.2, Swift 6.4.2):
- FluidAudio pinned at `exact: "0.18.6"` with traits `["Diarizer"]` (drops TTS and the NeMo text-normalization engine). Clean build ~13 s
- Sample: `meetcap/samples/sample.wav`, 23 s of macOS `say` speech from `meetcap/samples/script.txt` (WAV is gitignored; regenerate with `say -f script.txt -o s.aiff && afconvert -f WAVE -d LEI16@16000 -c 1 s.aiff sample.wav`)
- `meetcap transcribe <file> [--model v2|v3|ultra]`, default v3. v2 and v3 both transcribed it near word-perfect (only comma/period differences)
- Model cache: `~/Library/Application Support/FluidAudio/Models/<repo>/`. Parakeet v3 461 MB, v2 451 MB, Silero VAD 1 MB. v2 download took ~14 s
- First load compiles the Core ML encoder (~14 s, once per model); warm load 0.1–0.2 s. Batch speed ~115x (v3) and ~185x (v2) real time
- v2 prints a harmless-looking `E5RT ... zero shape error` line to stderr; output is still correct
- FluidAudio logs to stderr at INFO; quiet this before Phase 1

### Phase 1: Live mic → streaming transcript
- [x] AVAudioEngine mic capture → 16 kHz mono float
- [x] Silero VAD (streaming) + Parakeet streaming ASR + EOU → one line per utterance
- [x] Append `[HH:MM:SS] Dan: ...` to `transcript.txt` (flush per line)
- [x] Measure latency from end of speech to written line; target < 2–3 s
- [x] Mic permission prompt works from Terminal (the plain binary works in stock Ghostty; Montty needs the `com.apple.security.device.audio-input` entitlement. `meetcap.app` holds its own permission, so it works from any terminal)
- [x] Package `meetcap.app`: build script makes the bundle (Info.plist with `LSUIElement`, mic usage string), signs it, and launches it with `open` with args, log files for stdout/stderr and a pid file. The mic prompt names meetcap
- **Done when:** talking produces clean lines in a tailing terminal within the latency target

Phase 1 results so far (2026-12-10):
- `meetcap listen [--out transcript.txt] [--speaker Dan] [--input file] [--final tdt|eou] [--model v2|v3|ultra] [--eou-debounce ms] [--verbose]`. `--input` plays a file at real-time pace through the same pipeline, for repeatable tests. Ctrl-C/SIGTERM flushes the open utterance. Per-line latency and end reason go to stderr, and a median/p90 summary prints on exit
- Pipeline: Silero VAD on 256 ms chunks opens an utterance (0.5 s pre-roll); audio goes to the Parakeet EOU 120M streaming model (160 ms chunks) until it confirms end of utterance; fallbacks are 2 s of VAD silence or 30 s max length. The final text is a Parakeet TDT v3 batch pass over the utterance audio (50–100 ms each)
- `--final eou` (the EOU model's own text) is lowercase with no punctuation and makes more errors ("lawn" for "launch", "preoby" for "Priya by"), so TDT stays the default
- Test file `meetcap/samples/utterances.txt` (6 utterances, 0.8–3 s pauses, rendered with `say` into `utterances.wav`, gitignored). File playback, debug build: all 6 lines correct, all ended by EOU, the 0.8 s mid-sentence pause did not split the line. Latency (end of last voiced VAD chunk → line written; may read up to 0.26 s low): debounce 1280 ms median 1.66 s, p90 1.96 s; 960 ms median 1.25 s; 640 ms median 0.98 s. Default stays 1280 ms until real-voice testing shows how often natural pauses split lines
- EOU model download ~25 s on first run (`~/Library/Application Support/FluidAudio/Models/parakeet-eou-streaming/`); warm model load 0.3 s
- Live mic (2026-12-10, `say` through the speakers into the Babyface mic, run in stock Ghostty): 5 lines, every word right; median 1.39 s, p90 2.28 s. 3 lines ended by EOU, 2 by the 2 s silence fallback. "Can we move the launch…? Yes." merged into one line (2 s pause, EOU did not confirm through the room). One 2.8 s non-speech blip was dropped as empty
- Multichannel input bug, fixed: the default input is an RME Babyface FM3 (48 kHz, 14 channels, mic on channel 1). AVAudioConverter's 14→1 downmix came out as exact digital silence, so meetcap now takes one channel (`--channel N`, default 1) and resamples mono→mono. `--meter` prints per-channel peaks plus a per-second level and VAD probability, to find the right channel on a new setup. The channel belongs in the Phase 4 config file
- Mic access: the binary embeds an Info.plist with `NSMicrophoneUsageDescription`; macOS attributes the permission to the terminal app (Ghostty). From inside a Claude Code shell the request is refused without a prompt, so the first mic run has to be started from a plain terminal window

- `meetcap.app` (2026-12-10): `meetcap/scripts/build-app.sh` does a release build into `meetcap/dist/meetcap.app` (gitignored). `Support/Info.plist` is shared by the bundle and the binary: `com.dantanner.meetcap`, `LSUIElement`, mic and system-audio (`NSAudioCaptureUsageDescription`, for Phase 2) usage strings. Signed with the hardened runtime, the `audio-input` entitlement (`Support/meetcap.entitlements`) and the first valid Apple Development certificate (override with `MEETCAP_SIGN_IDENTITY`; ad-hoc if none, which makes macOS ask again after each build). `meetcap/scripts/meetcap-app.sh start|stop|status <dir> [listen options]` launches it with `open -n -g`, writing `<dir>/transcript.txt`, `meetcap.log` and `meetcap.pid` (from the new `--pid-file` option); `stop` sends SIGTERM and waits for exit. Started from inside a Claude Code shell, it captured the mic and transcribed the test script word for word (median 1.47 s). `meet start`/`stop` in Phase 5 can wrap this script

- Real voice (2026-12-10, Dan reading aloud into the Babyface mic via `meetcap.app`, ~20 s): 2 lines, every word right, both ended by EOU, latency 1.51 s and 1.69 s. Unscripted conversation with hesitations is still untested; tune `--eou-debounce` and the silence fallback in Phase 6 if lines split or merge badly

### Phase 2: Call audio via process tap
- [x] Find the running Teams/Slack processes by bundle ID (including helper processes that produce audio)
- [x] Core Audio process tap → aggregate device → 16 kHz mono stream (AudioCap repo as reference)
- [x] Second ASR pipeline on call audio; lines labeled `Call:` for now
- [x] Handle the app starting or quitting mid-run (re-attach the tap)
- [x] Speaker bleed: with speakers instead of headphones the mic hears the call. Pick a rule (recommend headphones; optionally drop mic segments that overlap call speech)
- [x] Write a BlackHole fallback note in the README
- [x] Real Slack huddle: both `Dan:` and `Call:` lines (2026-12-11, speakers)
- [x] Solo echo test during a one-person Slack huddle, on speakers with echo cancellation on: `Dan:` lines hold only Dan's words (2026-12-11; replaces a second two-person huddle, so the check needs no one else)
- **Done when:** a real Slack huddle produces both `Dan:` and `Call:` lines (the Teams check moved to Phase 7 on 2026-12-10: Teams is not installed on the personal Mac)

Phase 2 results (2026-12-10):
- `meetcap listen` now runs two pipelines in one process, `--sources mic,call` by default. They share the VAD and TDT models; each has its own EOU model. One writer serializes lines into `transcript.txt`. `--call-speaker` sets the call label (default `Call`)
- `CallCapture.swift`: one stereo-mixdown `CATapDescription` over every Core Audio process object whose bundle ID equals or starts with `<id>.` for an entry in `--call-apps` (default `com.microsoft.teams2,com.tinyspeck.slackmacgap`), or whose executable name equals an entry (for tests: `--call-apps afplay`). Private, unmuted tap in a private tap-only aggregate device (no sub-device: putting the Babyface in as clock device also opened its 14-channel input, delivered ahead of the tap's buffer). Tap format here: 48 kHz stereo interleaved float, averaged to mono and resampled to 16 kHz
- Re-attach: listens for Core Audio process-list and default-output changes (plus a 5 s backstop poll) and rebuilds the tap when the matching set changes; on detach it pushes 3 s of silence to close an open utterance. With a 2 s poll only, the first ~2 s of a newly started process were lost; with the listener, none
- `meetcap processes` lists Core Audio clients with pid, bundle ID, executable and playing/recording state. Slack here: `com.tinyspeck.slackmacgap` and two `com.tinyspeck.slackmacgap.helper` processes, both matched by the prefix rule
- System-audio permission: `NSAudioCaptureUsageDescription` in Info.plist; macOS has no public preflight call. A tap without permission delivers exact zeros, so meetcap warns when a tapped process reports it is playing but the tap's peak is 0. The first test run got silence, then later runs worked, which fits a permission prompt answered during the first run
- Tests (`meetcap.app`, `afplay` as the tapped app through the Babyface speakers): call only, the 5 test utterances word for word, latency 1.5–2.0 s. Mic and call together: both sides transcribed; latency median ~2.0 s per side (vs ~1.5 s one pipeline). Two `afplay` runs in a row re-attached each time
- Bleed rule: headphones recommended; on by default, a mic line is dropped when ≥60% of its words appear in call lines overlapping its time (±2 s). While call audio was voiced near the mic utterance, the mic line waits up to 1.2 s for its call twin; otherwise it is written at once, so with headphones there is no delay unless both talk at once. `--keep-bleed` turns it off. Speaker test: all 4 bled mic lines dropped, call lines kept. A short genuine reply that repeats the call's words at the same moment (both say "yes") would be dropped too
- BlackHole fallback documented in `README.md`; using it needs a `--call-device` option that is not built
- Real Slack huddle (2026-12-11, ~10 min, two people, Dan on speakers): the tap attached to Slack and both helpers at once. 39 `Call:` lines, near word-perfect, latency median 1.67 s, p90 2.18 s. `Call:` never contained Dan (the remote side's Slack cancels echo). The mic heard the call loudly: the text filter dropped 9 pure-bleed lines, but most `Dan:` lines mixed both voices and were kept, 11 of 26 ran to the 30 s cap because the mic never went quiet, and one dropped line ended with Dan's own words. Lines written at finish but stamped with their start land out of order in the file; `meet tail` should sort by time
- Bleed rule changed (Dan, 2026-12-11: no headphones): echo cancellation on the mic is on by default. `AVAudioInputNode.setVoiceProcessingEnabled(true)` with other-audio ducking off; the processed voice is channel 1 (the voice-processing input reports 31 channels with the Babyface FM3 input and Babyface Pro output), so `--channel` does not apply; `--no-echo-cancel` turns it off. Touching `engine.mainMixerNode` made output init fail (-10875); without it, it starts. Test: the test utterances played through the speakers with the text filter off (`--keep-bleed`) produced no `Dan:` bleed lines, while Dan talking over the playback came through clean. The text filter stays on as a backstop
- Solo echo test (2026-12-11): `meetcap/scripts/echo-test.sh [--huddle] [--robot "MacBook Pro Speakers"]` plays `conversation.wav` through the default output as the fake call while "Dan" says `samples/echo-script.txt` over it, then scores both sides (`echo-score.py`). Without `--robot` it prompts Dan to read the lines. `--robot` uses a synthetic voice on a second output device, which the echo canceller leaves alone. `--huddle` requires Slack to hold the mic at each check during the run. The text bleed filter is off. Results, all `--robot`: during a solo huddle, 46/49 script words (the misses are spelling, "7" for "seven"), 0 call phrases in `Dan:` lines, 141/142 call words, pass twice; no huddle, pass; control with `--no-echo-cancel`, 130 call phrases leaked, fail. Not covered: Dan's real voice over the call, and a remote voice through Slack's own playback with echo cancellation on
- Slack had released the mic right after meetcap stopped in one run and was back on it under a minute later. Cause unknown; possibly Slack restarting its audio when meetcap's voice processing shuts down. Check on a real call that starting and stopping meetcap does not interrupt the call audio
- Voice processing side effects (2026-12-16): Dan saw quieter audio, and choppy audio both ways in 2 of 10 Teams meetings, evident from the start and cleared by rejoining. Measured with a stand-in call app on the Babyface FM3 and Babyface Pro: with ducking at `.min`, other apps play 8 dB quieter the whole time (default ducking is 30 dB; `enableAdvancedDucking` made it 30 dB). Starting voice processing next to a running call app costs it 0.7-1.3 s of audio, and in 2 of 3 first starts a burst of 3 device changes in 5 s (3 rebuilds, ~6 s lost). With Otto started first, the call app joined cleanly 3 of 3 times. The process tap caused no glitches. A warning at start when a call app is already using the mic was built and then dropped (Dan, 2026-12-16); the README tells people to start Otto first. Not done: an own echo canceller fed by the tap, which would remove the ducking and the reconfiguration

### Phase 3: Diarization and speaker names on the call stream
- [x] Sortformer streaming diarization on call audio
- [x] Merge speaker IDs with ASR segments → `Speaker N:`
- [x] `speakers.json` mapping; `transcript.txt` keeps raw `Speaker N`, Claude applies the names
- [ ] Measure accuracy on a 3–4 person call; note crosstalk behavior
- [x] Spike: dump the Slack huddle window's Accessibility tree during a huddle (Electron may need `AXManualAccessibility` set on the app) and find the participant list and the active-speaker indicator. Record what is readable
- [x] Active-speaker reader: poll the call app's window (Accessibility permission for meetcap.app) and log `(time, name)` while someone is highlighted
- [ ] Name voting (code and unit tests done 2026-12-11; tick after a real multi-person huddle): for each `Speaker N` segment, count which highlighted name overlaps it; once one name leads clearly over several segments, write `Speaker N` → name into `speakers.json`. Manual names from Dan always win
- [ ] Participant list (window reading done, seen with Dan's tile only) (names even when nobody is highlighted): from the window if readable; the Slack Web API (huddle message participants) only through an approved route on the work Mac
- [x] Teams: Accessibility spike and tile reader (done on the personal Mac 2026-12-13; confirm on the work Mac in Phase 7)
- **Done when:** a multi-person call shows stable speaker labels, and a Slack huddle maps most speakers to their real names without manual input

Phase 3 results so far (2026-12-11):
- `Diarization.swift`: `CallDiarizer` runs FluidAudio's streaming Sortformer (`balancedV2_1`: 4 speaker slots, 80 ms frames, ~1 s finalization latency; one variant is 230–250 MB, downloaded on first run into `~/Library/Application Support/FluidAudio/Models/sortformer/`) on its own actor. A tee in front of the call listener feeds it every call sample, so a stream sample index means the same moment in both, and the listener can wait for diarization without starving it. On by default for the call stream (`--no-diarize` to turn off); `--diarize` turns it on for an `--input` file
- Merge: when a call utterance ends, each TDT word (token timings → words) goes to the slot most active during it. Word times run ~0.2 s ahead of the audio and a word's end stretches across the silence after it, so each word is judged on its first 0.4 s, shifted 0.2 s. Words become runs per slot; runs under 1 s and 3 words, or with no active slot, fold into the neighbor nearest in time. Each run is its own `Speaker N` line, numbered by first appearance (Sortformer's slot order is arbitrary). A line with no active slot keeps the `--call-speaker` label. The listener waits only for frames up to the last word, not the trailing silence
- Level: the tap delivers audio after the system volume (live peak 0.09 where the file peaks 0.89). At that level Sortformer put a new speaker's first turn in another speaker's slot; normalized, it did not. `LevelGain` scales only the diarizer's input toward -20 dBFS speech RMS (0.2 s attack, 3 s release, up to +30 dB)
- Segmentation fixes found by diarization, apply to mic and call: at a quick turn change the EOU model can confirm while the next speaker is talking, and the cut split a word, which both TDT passes then transcribed ("I'd rather be able to." + "I'd rather do…"). EOU now ends an utterance only after ≥0.5 s of VAD silence (usually already true, so no added delay); the next speaker otherwise stays in the utterance and is split off by speaker. The 30 s cap now waits for a silent chunk, with a hard cut at 35 s. Mic test file: same text and latency as before
- Test file: `meetcap/samples/conversation.txt` (12 turns, 3 `say` voices, 0.3–1.2 s gaps), rendered by `meetcap/scripts/render-conversation.sh` into `conversation.wav` and `conversation.truth` (turn times; both gitignored). Samantha and Karen are merged by every Sortformer variant (fast/balanced/high-context, v2 and v2.1), so the third voice is Rishi; Fred and Moira split their first turn across two slots
- Results: file at full level, every turn and every boundary word on the right speaker. Live through the tap (`afplay`, `meetcap.app`) and its 16 kHz dump replayed, and the file at -20 dB: all turns right except, in one of them, the first turn of a new speaker splits mid-turn into another speaker's slot (Sortformer has seconds of history at that point; small input changes move the flip around). Latency with diarization: median ~1.3 s on the conversation (EOU fires after the turn), 2.2 s vs 1.7 s on the single-speaker file, where EOU confirms soon after the last word and the wait is Sortformer's ~1 s lookahead. Using Sortformer's tentative (right-context) predictions for the last words would cut that wait, at some accuracy cost at turn changes; a Phase 6 tuning option
- Accessibility spike tool (2026-12-11): `meetcap ax-dump <dir> [--app <bundle-id>] [--window <title-text>] [--watch <seconds>]` turns on `AXManualAccessibility`, writes every window's tree (role, labels, DOM id, DOM class list) to `tree.txt`, logs lines that appear or disappear to `changes.txt`, then restores the setting. Needs Accessibility permission for whatever launches it. Tested on Finder only: 1605 elements in 0.74 s (~0.5 ms each), so the active-speaker reader has to poll a small subtree, not the whole window. The output holds message text, so keep it out of the repo
- Slack spike result (2026-12-11, Slack 4.53.304, solo huddle in its own window): everything needed is readable. Each participant is an `AXCell` of class `p-huddle_peer_tile`, titled "View <name>'s profile", with DOM id `huddle-grid-gridcell-…<user id>` (`self_` before the id on Dan's own tile). While the person speaks, overlays inside the tile have the class `p-huddle_peer_tile__overlay--active_speaker`; over 60 s of alternating speech and silence it switched on and off in step. Not checked: other people's tiles (assumed the same form), a minimized or covered window, the layout during screen sharing
- `SpeakerNames.swift`: `HuddleReader` polls the huddle window every 200 ms (19 ms per read, thread panel skipped); `SpeakerNamer` gives each `Speaker N` run of ≥1 s one vote for the name highlighted in ≥50% of its samples and at least twice as often as any other, ignoring Dan's own tile. A speaker is named at ≥3 votes with ≥2/3 of the total. `speakers.json` sits next to `transcript.txt`: `{"participants": [...], "speakers": {"Speaker 1": {"name": "...", "source": "auto"}}}`. meetcap only replaces `"source": "auto"` entries, so in Phase 5 Claude must write `"source": "manual"`. `--no-names` turns it off; `meetcap huddle [--watch s]` prints participants and highlights. Voting and file rules have unit tests (`swift test`); no real multi-person call yet. `meetcap.app` checked against the live solo huddle: it picked up the Accessibility permission while running, found the huddle window, and the huddle stayed up after `stop`
- Teams spike and reader (2026-12-13, Teams 26304.1206.5384.1209, personal account, one guest on another device): call audio arrives under `com.microsoft.teams2` and was transcribed and split by speaker. Each other person is an `AXMenuItem` titled "<name>, video is on, muted, Context menu is available", with the name alone in a text inside it. An unmuted tile has an outline element that gets the class `vdi-frame-occlusion` while they speak; it dropped out at pauses that match gaps in the transcript. Dan's own tile is an `AXImage` titled "Myself video, …". `HuddleWindow` now reads Slack or Teams, whichever has a call window (21 ms per read); checked live with `meetcap huddle --watch`. Titles are matched in English. In a 3-minute Teams call with one other person, `Speaker 1` was named from the window after 3 votes, and all 13 votes agreed. `meet/prompt.md` now tells Claude to name speakers only when Dan says who someone is: in an earlier run it saved its own guess, which overrides the automatic name. Not checked: several remote people, camera off, screen sharing, the small floating window, the work account's Teams
- Not yet measured: a real 3–4 person call, crosstalk, more than 4 speakers (Sortformer's hard limit: a fifth speaker is merged or missed)

### Phase 4: Triggers and the event file
- [x] Config file load with defaults (`~/.config/meeting-assistant/config.json`)
- [x] Global hotkey (Carbon `RegisterEventHotKey`, which needs no Accessibility permission). On press: play a sound and capture the next mic utterance as `ask` text, with a timeout
- [x] Wake-phrase match on mic lines (configurable list, fuzzy). The text after the phrase becomes the ask; if empty, the next utterance does
- [x] 10-minute `notes` ticks
- [x] JSON-lines writer for `asks.txt`
- [x] Real voice: Dan asks by wake phrase (2026-12-11)
- [ ] Real use: Dan asks by hotkey (done 2026-12-12, two asks in a solo run), and a 10-minute normal conversation shows no false trigger
- **Done when:** a hotkey press or "Hey Otto, …" produces the right `ask` event, and no false triggers show up in a 10-minute normal conversation

Phase 4 results so far (2026-12-11):
- `Config.swift`: keys `wakePhrases`, `hotkey` (default `ctrl+opt+o`), `callApps`, `notesIntervalMinutes`, `retentionDays`, `defaultModel`, `micChannel`; all optional, flags win, `--config <path>` reads another file, `meetcap config` prints the settings in effect
- `Triggers.swift`: `asks.txt` is written next to `--out` whenever the mic is captured (`--no-triggers` turns it off, `--triggers` turns it on for an `--input` file). Only mic lines can trigger, and only after the bleed filter, so nobody on the call can. The hotkey plays a sound (Tink) and the next utterance that starts within 10 s is the ask; pressing it mid-speech cuts the open utterance if it is older than 1.5 s. "Hey Otto" with nothing after it does the same. No speech plays Basso. A notes tick is skipped when no line was written since the last one, to save a Claude call
- Wake matching: "hey" must match up to i/y and a/e; "otto" also matches by a coarse sound key or one letter off. Across 7 `say` voices Parakeet wrote "Otto", "auto" or "Oto" in 12 of 14 sentences (the old Fred voice gave "I don't know"). Said alone it once came out "Hei auto"; Tessa's bare phrase came out "Hey autumn", which does not match. If Dan's voice gives another spelling, add it to `wakePhrases`
- The hotkey needs the AppKit event loop, so `main.swift` now runs `NSApplication` on the main thread and the commands in a task
- Dan's voice through the mic (2026-12-11, ~1 min): "Hey Otto." alone armed it, and "Hey Auto use the say command…" became one wake ask with the right text. No hotkey press in that run
- Test: a scripted `say` stream with a synthetic key press gave the wake ask, the bare-wake ask, the hotkey ask and the notes ticks, and "They ought to ship the auto scaling change" did not trigger

- Deaf mic bug, fixed (2026-12-11): Dan's second run registered four hotkey presses but heard no speech. The mic engine had stopped (no audio thread, not listed as recording); macOS stops an `AVAudioEngine` when the audio setup changes and the app must restart it. Likely trigger: the output device switched (that run's voice-processing input had 17 channels, later ones 31). `MicCapture` now has a watchdog: no buffers for 1.5 s rebuilds the engine on the current devices and logs it. Tested by stopping the engine on purpose (`--test-stop-mic <s>`): audio was back within a few seconds. Not yet tested with a real device switch

### Phase 5: `meet` CLI and the Claude Code session
- [x] `meet start "purpose" [--model]`: meeting folder, launch meetcap (background, pid file), launch `claude` in the meeting folder with the meeting prompt
- [x] Meeting prompt (system prompt or skill): monitor `asks.txt`; on ask, read the transcript tail, notes and speakers, and answer briefly; on notes, update `notes.md`; on stop, write `summary.md`; stay silent otherwise; hand hard questions to an Opus subagent; when Dan names someone by reference ("that was Priya", "the one who talked about X is Priya", "that wasn't Marcus, it was Priya"), resolve it to a `Speaker N` from the transcript, update `speakers.json` (manual names override automatic ones) and confirm in one line which lines it matched
- [x] `meet tail --minutes N` helper (applies speaker names)
- [x] Claude Code permissions/settings for the meeting folder: allow reads, web search, writes in the folder; ask for external actions
- [x] `meet stop`: stop event → wait for summary.md (timeout) → stop meetcap
- [x] Check that the Monitor tool works with `tail -F` on `asks.txt` and wakes per event
- [ ] One real meeting from `~/Meetings` (the 30-minute monitor restart passed in a solo run, 2026-12-12)
- **Done when:** an end-to-end mock meeting works: ask by hotkey, ask by wake phrase, a notes tick, and stop → summary

Phase 5 results (2026-12-11):
- `meet/meet` (Python, standard library) and `meet/prompt.md` (the session's instructions). `meet start "purpose" [--model M] [-- listen options]`, `resume`, `stop`, `status`; for the session: `watch`, `tail --minutes N | --new | --all`, `name "Speaker 2" "Priya"`. Tests: `python3 -m unittest discover -s meet/tests`
- `meet watch` replaces `tail -F asks.txt`: the Monitor tool kills its command after at most 30 minutes, and a restarted `tail` would lose or repeat asks. `watch` saves its position, and also reports when capture dies. The restart is covered by unit tests, by `meet resume`, and by a real expiry (solo run, 2026-12-12): Claude restarted the monitor 1 s after the expiry notice, and a hotkey ask 3 min later arrived once. No event fell inside the gap itself
- `meet stop` stops capture first and sends the stop event after, the reverse of the order listed above, so the last words are in the transcript the summary is written from
- Permissions: manual mode with an allow list (the `meet` commands, writing `notes.md` and `summary.md`, web search, subagents), and read access to `codeDirs` from the config (default `~/code`). Everything else asks, including fetching a web page, because the transcript is other people's words and a fetched URL can carry data out
- Mock meetings with synthetic speech and the real Claude session: wake ask, hotkey ask, notes tick and stop → summary all worked with no permission prompt. An answer appears ~2 s after its event. "That was Priya" named the right speaker, an Opus handoff came back in ~15 s, `meet resume` continued the conversation, and a `touch` outside the meeting folder was held for approval
- Ending a meeting (2026-12-13), tested with real Claude sessions and made-up transcript lines: typing "end the meeting" stopped capture and gave a summary in ~5 s; quitting Claude and pressing Enter at the question did too, in a one-off `claude --continue --print` run; closing the terminal window did the same in the background; answering `n` kept recording. Claude Code shows its own "Background work is running" question first, because of the monitor. Not yet tested: ending by voice
- Repo context (2026-12-14), checked with Claude Code 2.1.347: `--add-dir` alone loads no `CLAUDE.md`, not even after Claude reads a file in that repo. `CLAUDE_CODE_ADDITIONAL_DIRECTORIES_CLAUDE_MD=1` loads the one at the root of each added folder, also when the repo is inside another added folder (`~/code`). It loaded nothing from a scratch repo that had never been trusted, so `prompt.md` also tells Claude to read a repo's `CLAUDE.md` itself before answering from its code. The folder is saved as `codeDir` in `meeting.json` for `resume` and `finish`
- Trusting a parent folder is enough: new meeting folders below a trusted one started without the question
- For the Phase 6 cost check: a session starts at ~38k tokens of context before the meeting adds anything, and every request re-reads it (cached). Dan's global plugins and MCP servers are part of that; `--strict-mcp-config` or fewer plugins would shrink it
- First start in `~/Meetings` shows Claude Code's folder-trust question; accepting it for a parent folder covers the meeting folders below it

### Phase 6: Retention, cost and polish
- [x] Purge raw files older than 7 days on each `meet start`/`meet stop` (optionally also a launchd job)
- [ ] Cost check: run a real 30–60 min meeting and record `/cost` or `/usage`; record the numbers here
- [ ] Tune: transcript tail length, notes interval, effort, when to escalate to Opus
- [x] README: install, permissions, usage, troubleshooting
- [ ] Reminders to end a forgotten meeting (code, unit tests and a notification from the built app done 2026-12-14; tick after clicking End meeting in a real meeting, and after a real call end is noticed)
- **Done when:** a week of real use with the measured cost within budget

Phase 6 results so far (2026-12-11):
- Purge: `meet start` and `meet stop` (after the summary) delete `transcript.txt`, `asks.txt` and also `meetcap.log`, because the log repeats every transcript line. Age is the last write to any of the three. Only folders with a `meeting.json` count, so hand-made test folders are left alone. No launchd job, so nothing is purged between meetings
- Not covered by the purge: Claude Code's own session files under `~/.claude/projects` hold the transcript lines Claude read, for 30 days by default
- Solo run cost (2026-12-12, 34 min, Sonnet 5.5, 2 asks, 3 notes ticks, summary, 11 transcript lines), from the session file: 22 requests, 1,134,489 cache-read, 57,562 cache-write (1 h), 1,878 output tokens, about $0.36 at API list prices. About $0.21 of it is loading the ~52k-token starting context
- The cost check and tuning wait for a real meeting
- Reminders (decided 2026-12-14): `Reminders.swift` shows a macOS notification with End meeting / Keep recording when the call ended (the call app has not held the mic and no call line came for 2 min), after 15 min without a transcript line, and at 3 h, then hourly. Times are in the config; 0 turns one off. All local, no Claude call. A meeting never ends by itself, and notes ticks go on while a reminder is unanswered, because the tool is also for in-person meetings. End meeting stops capture, then writes the `stop` event, so the open Claude session writes the summary; if Claude was quit, `meet finish` does
- Not checked: whether Teams and Slack let go of the mic on mute or keep it after a call

### Phase 6b: Build and release pipeline
- [x] Public repo and shared tap
- [x] CI (`just check`), release workflow, cask, `just bump`
- [x] Developer ID Application certificate and the release secrets (`release/setup-secrets.sh`)
- [x] First release, installed from the cask
- **Done when:** `brew install --cask dtanner/tap/meeting-assistant` gives a working `meet start`

### Phase 6c: Menu bar app for recent summaries
- [x] Menu bar item with the 10 most recent meetings that have a summary, and Open Meetings Folder
- [x] Summary window: rendered Markdown, light and dark, Notes tab when there is a `notes.md`, Copy as Markdown, Show in Finder
- [x] Ships inside `Meeting Assistant.app`; opening the app starts it
- [ ] Start at Login (code done 2026-12-14; tick after it came back after a real login)
- [ ] All meetings: a searchable list
- **Done when:** a past summary is two clicks away, without a terminal

Phase 6c notes (2026-12-14):
- `meetingsmenu` is a second target in the `meetcap` package, bundled as `Contents/Library/LoginItems/Meeting Assistant Menu.app` (`com.dantanner.meetcap.menu`). It is its own process because the menu stays up between meetings and must not be able to disturb a recording. It only reads files, and starts a meeting by running `meet open`; no Claude calls and no permissions
- Rendering: swift-markdown (pinned) to HTML in a web view with JavaScript off. Text from a call ends up in summaries, so HTML in them is shown as text, images are not loaded, and only http, https and mailto links open, in the browser
- Listed are folders with a `meeting.json` and a non-empty `summary.md`; the title is the meeting's purpose
- `build-app.sh` quits a menu bar app running from `dist` and opens the new one

### Phase 6d: Start a meeting from the menu
- [x] `folders` and `terminal` in the config file, `meet start --folder`, `meet open`
- [x] Start Meeting in the menu bar app: No Folder, saved folders, Choose Folder…, greyed out while recording
- [x] Keep a chosen folder in the menu, Remove Folder, Open Config File; `meet folder add | remove` do the writing
- [x] `meetingsDir` in the config file for `meet` and the menu bar app (issue #4)
- [ ] Montty opens a tab for a caller outside its panes (tednaleid/montty pull request 14, opened 2026-12-14)
- [ ] A real meeting started from the menu
- **Done when:** menu → Start Meeting → a saved folder gives a recording meeting in the chosen terminal

### Phase 6e: Attach an existing Claude session (issue #5)

How it works: `.responder` in the meeting folder names the session that answers. `otto start` and `otto resume` give their session a token in `OTTO_SESSION`, which survives `/clear`; any other session is known by `CLAUDE_CODE_SESSION_ID`. Without a `.responder` (a meeting started by an older version) any session may watch, as before.

- [x] Responder tracking: `otto watch` holds a lock, so events arrive once, and ends with a `replaced` event when another session attaches. A restarted watch, also after `/clear`, keeps its meeting. `tail --new` refuses in a replaced session. Quitting a replaced `otto start` session, or closing its window, leaves the meeting alone
- [x] `otto attach [purpose]`: starts capture if nothing is recording, makes the calling session the responder, prints the instructions. A session finds the meeting it attached to even after another one has started
- [x] One `prompt.md` with full paths for both ways in; `attached.md` adds what differs for an attached session
- [x] `otto resume` and `otto finish` reopen the attached session from its own directory, with a fresh session as the fallback for the summary
- [x] The `/otto` skill, shipped in `Otto.app`; `otto skill install` links it into `~/.claude/skills` and asks before adding allow rules and a `SessionEnd` hook that says when a closed session leaves its meeting recording
- [x] README
- [ ] A real meeting with `otto start`, since its prompt changed
- [ ] A real meeting with `/otto`, with a takeover and a quit in the middle
- **Done when:** `/otto` in a working session answers "Hey Otto" with that session's context, and `otto start` works as before

Phase 6e results (2026-12-15), with a fake recorder, made-up transcript lines and real Claude sessions (Claude Code 2.1.347, Sonnet 5.5):
- `/otto` answered from what the session knew before the meeting, wrote notes, and was replaced by a second session without losing or repeating an event. The replaced session still answered a typed question about the transcript
- Quitting the attached session kept recording; `otto finish` reopened that session and it wrote the summary
- `otto start` in a terminal: monitor, ask, quitting Claude, Enter at the question, and the summary all worked with the reworded prompt
- Monitor commands get `CLAUDE_CODE_SESSION_ID`, which Claude Code documents only for Bash
- A killed Claude leaves its monitor command running, so `otto watch` ends by itself once nobody reads its output
- A skill's `allowed-tools` end at the user's next message, so `otto skill install` offers rules for the settings file
- A `SessionEnd` hook in a skill's frontmatter is registered but doesn't run on `/exit`, so that hook goes in the settings file too. It can't ask, and its message shows only with exit code 2, after Claude Code's own "failed"

### Phase 6f: Search and recap past meetings

Design: https://claude.ai/artifact/Rcn4eGwpkjqTQbXbXAwhPv

- [x] `meeting.json` gets `started` at the start, and `ended` and `participants` when `otto` stops capture; older meetings fall back to the folder name and file times
- [x] `otto list`, `search`, `show` with `--since`/`--until`/`--with`/`--folder`/`--json`; `aliases` in the config file
- [x] `items.json` written with `summary.md` (prompt), parsed from the summary or notes headings when missing; `otto items`, `otto item`, `otto reindex`; status in `.otto/items.json`
- [x] `/otto-recall` skill: answers questions, plans a recap that `otto recap` renders as HTML; installed by `otto skill install`
- [x] README
- [ ] A real meeting ends with a valid `items.json`
- [ ] `/otto-recall` answers "what did I say I'd do" about a real meeting, and makes a recap page
- **Done when:** a recap since yesterday lists the open items of real meetings, and an item closed with `otto item` drops out of the next one

Phase 6f notes (2026-12-16):
- Item ids are the first 6 hex digits of a hash of the meeting folder, kind and words of the text, so they stay the same when `items.json` is written again; `otto item` takes 4 or more of them. An item from `notes.md` gets a new id if the summary rewords it, so a status set during the meeting may not carry over
- The recap page is rendered by `otto` from a short JSON plan Claude writes (groups, merged ids, notes), not written by Claude as HTML: fewer output tokens, the same look every time, and text from calls is escaped. Open items in the range that no group names are listed at the end, so nothing is lost
- A meeting counts for `--since` if it started before and ran past it, but an older meeting's end is guessed from file times, so none counts as longer than 12 hours

### Phase 6g: Meetings run in their folder, recent folders in the menu

- [x] `otto start` with a folder, or in a repo, runs Claude there. `meeting.json` keeps the session's ID as `folderSession`, because `--continue` would open the last session in the repo, whatever it was about
- [x] Recent folders in the Start Meeting menu (`RecentFolders.swift`)
- [x] README
- [x] Dan approves the two changed decisions: Repo context, Starting from the menu (2026-12-16, with pull request 12)
- [ ] A real meeting started from a recent folder
- **Done when:** menu → Start Meeting → a recent folder gives a meeting whose Claude session runs in that folder

Phase 6g notes (2026-12-16), checked with Claude Code 2.1.350 in print mode:
- Claude runs in the repo, loads its `CLAUDE.md`, runs its hooks, writes `notes.md` in the meeting folder, and is resumed by ID after another session was used in the repo
- In a folder that was never trusted, Claude Code loads no `CLAUDE.md`, with or without Otto. In a terminal it asks about trust first
- After `/clear`, `otto resume` and `otto finish` should reopen the conversation from before it, since the saved ID is the first one. Not tested
- If the folder is gone when the summary is due, a fresh session in the meeting folder writes it

### Phase 6h: Show in the menu bar that a meeting is being recorded

- [x] Red icon with the time while recording (`RecordingIcon.swift`), checked every second, so a capture that crashed counts as ended
- [x] The menu bar app ignores a pid file from before the Mac last started, as `otto` does
- [x] `otto start` and `/otto` open the menu bar app
- [x] End Meeting… in the menu while recording. It asks first, then runs `otto stop`
- [x] README
- [x] Dan approves opening the menu bar app at the start of a meeting
- [ ] A real meeting with the new icon
- **Done when:** a meeting started in a terminal, with the menu bar app closed, shows the red icon until it ends

### Phase 7: Work Mac rollout
- [ ] Build from source on the work Mac; grant mic and system-audio-recording permissions
- [ ] Claude Code logged in with the work Console account (work policy allows recording, transcribing and sending transcripts to Claude, confirmed by Dan 2026-12-13; tell the others on the call)
- [ ] Add Slack/Jira MCP servers with approval required
- [ ] Re-check Teams bundle ID and tap behavior on the work build of Teams (`meetcap processes` during a call; adjust `--call-apps` if the audio comes from another bundle ID)
- [ ] Real Teams call produces both `Dan:` and `Call:` lines (moved from Phase 2)
- [ ] Confirm Teams speaker names on the work Mac (reader built 2026-12-13, see Phase 3)

## Open risks
- FluidAudio streaming API names and Sortformer streaming maturity: check against the current repo in Phase 0
- Process-tap behavior with Teams' audio helper processes
- Electron/WebView Accessibility trees in Slack and Teams change between releases; the speaker-name reader may break on an app update (manual names remain the fallback)
- Wake-phrase misrecognition of "Otto"
- Mic bleed when not using headphones
- Pro subscription usage limits during personal testing
