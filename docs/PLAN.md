# Meeting Assistant — Build Plan

Live meeting copilot for Teams and Slack huddles. Audio and transcription stay on the Mac. Claude only sees transcript text, and only when triggered.

Status: design decided 2026-12-10. Phase 0 done 2026-12-10.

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
- [ ] AVAudioEngine mic capture → 16 kHz mono float
- [ ] Silero VAD (streaming) + Parakeet streaming ASR + EOU → one line per utterance
- [ ] Append `[HH:MM:SS] Dan: ...` to `transcript.txt` (flush per line)
- [ ] Measure latency from end of speech to written line; target < 2–3 s
- [ ] Mic permission prompt works from Terminal
- **Done when:** talking produces clean lines in a tailing terminal within the latency target

### Phase 2: Call audio via process tap
- [ ] Find the running Teams/Slack processes by bundle ID (including helper processes that produce audio)
- [ ] Core Audio process tap → aggregate device → 16 kHz mono stream (AudioCap repo as reference)
- [ ] Second ASR pipeline on call audio; lines labeled `Call:` for now
- [ ] Handle the app starting or quitting mid-run (re-attach the tap)
- [ ] Speaker bleed: with speakers instead of headphones the mic hears the call. Pick a rule (recommend headphones; optionally drop mic segments that overlap call speech)
- [ ] Write a BlackHole fallback note in the README
- **Done when:** a real Teams call and a real Slack huddle produce both `Dan:` and `Call:` lines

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
- [ ] Re-check Teams bundle ID and tap behavior on the work build of Teams

## Open risks
- FluidAudio streaming API names and Sortformer streaming maturity: check against the current repo in Phase 0
- Process-tap behavior with Teams' audio helper processes
- Wake-phrase misrecognition of "Otto"
- Mic bleed when not using headphones
- Pro subscription usage limits during personal testing
