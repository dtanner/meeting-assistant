# Meeting Assistant — Build Plan

Live meeting copilot for Teams and Slack huddles. Audio and transcription stay on the Mac. Claude only sees transcript text, and only when triggered.

Status: design decided 2026-12-10. Phase 0 done 2026-12-10. Phase 1 done 2026-12-10. Phase 2 code done 2026-12-10; real Slack huddle test pending (Teams call test moved to Phase 7).

## Decisions

| Topic | Decision |
|---|---|
| Call apps | Teams desktop app (`com.microsoft.teams2`) and Slack desktop app (`com.tinyspeck.slackmacgap`); verify bundle IDs in Phase 2 |
| Audio capture | Mic and call audio stay separate streams. Mic = AVAudioEngine. Call audio = Core Audio process tap (macOS 14.4+, `CATapDescription`) on the Teams/Slack processes. BlackHole is a documented fallback only |
| ASR | FluidAudio: streaming Parakeet + EOU model for utterance boundaries; Silero VAD |
| Speakers | Mic lines are always `Dan`. Diarization (Sortformer streaming) runs only on call audio → `Speaker 1/2/...`. Names mapped manually during the meeting ("Speaker 2 is Priya") into `speakers.json` |
| Triggers | (1) Global hotkey = "mark + listen": a sound plays, then the next mic utterance becomes the instruction to Claude. (2) Wake phrase on the mic stream only, configurable list, default `Hey Otto` (fuzzy match: ASR may write "Auto", "Oddo") |
| Periodic notes | Every 10 min, a NOTES tick asks Claude to update `notes.md` (decisions, action items, open questions) |
| Output | Claude Code terminal only |
| Packaging | `meetcap` ships as a background app bundle (`meetcap.app`, no Dock icon) that `meet start` launches, so macOS grants mic and system-audio permission to meetcap itself, whatever terminal runs `meet` (decided 2026-12-10, after Montty without the audio-input entitlement blocked the mic). The plain binary stays for development and file tests |
| Launch | `meet start "purpose" [--model ...]` creates the meeting folder, starts capture, opens an interactive Claude Code session that monitors `asks.txt`. `meet stop` writes the summary, stops capture and cleans up |
| Model | Default Sonnet 5.5 (`claude-sonnet-5-5`). For hard questions the session hands off to an Opus 5.5 subagent (Agent tool, `model: opus`). `--model` overrides the default |
| Claude permissions | Read code/docs, web search, write files in the meeting folder, external actions (Slack/Jira via MCP) with per-action approval |
| Storage | `~/Meetings/YYYY-MM-DD-HHMM-<slug>/`. Keep `summary.md` and `notes.md`. Purge raw `transcript.txt` and `asks.txt` after 7 days |
| Consent | No tooling; Dan handles it |
| Billing | Personal dev: Claude Pro subscription (watch usage limits). Work: Console/API billing, budget < ~$200/mo |
| Config | `~/.config/meeting-assistant/config.json` (wake phrases, hotkey, app bundle IDs, notes interval, retention days, default model) |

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
           {"type":"stop","ts":"..."}        from `meet stop`

meet (CLI)
  start → mkdir meeting folder, purge old raw files, launch meetcap, launch `claude` with meeting prompt
  stop  → append stop event, wait for summary.md, stop meetcap
  tail  → print the last N minutes of transcript (what Claude calls on each ask)

Claude Code session (cwd = meeting folder)
  Monitor: tail -F asks.txt
  on ask:   `meet tail --minutes 3` + notes.md + speakers.json → short answer in the terminal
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
- [ ] Real Slack huddle: both `Dan:` and `Call:` lines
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

### Phase 3: Diarization on the call stream
- [ ] Sortformer streaming diarization on call audio
- [ ] Merge speaker IDs with ASR segments → `Speaker N:`
- [ ] `speakers.json` mapping; `transcript.txt` keeps raw `Speaker N`, Claude applies the names
- [ ] Measure accuracy on a 3–4 person call; note crosstalk behavior
- **Done when:** a multi-person call shows stable speaker labels

### Phase 4: Triggers and the event file
- [ ] Config file load with defaults (`~/.config/meeting-assistant/config.json`)
- [ ] Global hotkey (Carbon `RegisterEventHotKey`, which needs no Accessibility permission). On press: play a sound and capture the next mic utterance as `ask` text, with a timeout
- [ ] Wake-phrase match on mic lines (configurable list, fuzzy). The text after the phrase becomes the ask; if empty, the next utterance does
- [ ] 10-minute `notes` ticks
- [ ] JSON-lines writer for `asks.txt`
- **Done when:** a hotkey press or "Hey Otto, …" produces the right `ask` event, and no false triggers show up in a 10-minute normal conversation

### Phase 5: `meet` CLI and the Claude Code session
- [ ] `meet start "purpose" [--model]`: meeting folder, launch meetcap (background, pid file), launch `claude` in the meeting folder with the meeting prompt
- [ ] Meeting prompt (system prompt or skill): monitor `asks.txt`; on ask, read the transcript tail, notes and speakers, and answer briefly; on notes, update `notes.md`; on stop, write `summary.md`; stay silent otherwise; hand hard questions to an Opus subagent; update `speakers.json` when Dan names someone
- [ ] `meet tail --minutes N` helper (applies speaker names)
- [ ] Claude Code permissions/settings for the meeting folder: allow reads, web search, writes in the folder; ask for external actions
- [ ] `meet stop`: stop event → wait for summary.md (timeout) → stop meetcap
- [ ] Check that the Monitor tool works with `tail -F` on `asks.txt` and wakes per event
- **Done when:** an end-to-end mock meeting works: ask by hotkey, ask by wake phrase, a notes tick, and stop → summary

### Phase 6: Retention, cost and polish
- [ ] Purge raw files older than 7 days on each `meet start`/`meet stop` (optionally also a launchd job)
- [ ] Cost check: run a real 30–60 min meeting and record `/cost` or `/usage`; record the numbers here
- [ ] Tune: transcript tail length, notes interval, effort, when to escalate to Opus
- [ ] README: install, permissions, usage, troubleshooting
- **Done when:** a week of real use with the measured cost within budget

### Phase 7: Work Mac rollout
- [ ] Build from source on the work Mac; grant mic and system-audio-recording permissions
- [ ] Claude Code logged in with the work Console account (check the work policy on sending transcripts)
- [ ] Add Slack/Jira MCP servers with approval required
- [ ] Re-check Teams bundle ID and tap behavior on the work build of Teams (`meetcap processes` during a call; adjust `--call-apps` if the audio comes from another bundle ID)
- [ ] Real Teams call produces both `Dan:` and `Call:` lines (moved from Phase 2)

## Open risks
- FluidAudio streaming API names and Sortformer streaming maturity: check against the current repo in Phase 0
- Process-tap behavior with Teams' audio helper processes
- Wake-phrase misrecognition of "Otto"
- Mic bleed when not using headphones
- Pro subscription usage limits during personal testing
