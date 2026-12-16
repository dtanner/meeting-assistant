# Otto

Bring Claude Code into your Teams meetings and Slack huddles. Ask a question out loud and get an answer in your terminal, informed by the conversation, your code and the web.

> "Hey Otto, does the backfill retry failed rows?"

- **Answers during the meeting**, by voice or hotkey
- **Notes as you go**: decisions, action items and open questions, updated every 10 minutes
- **A summary at the end**, with speakers named from the call window where possible
- **Past summaries in the menu bar**, one click from a readable page
- **Private by design**: no bot joins the call, and recording and transcription happen on your Mac. Claude gets transcript text, never audio, and only when you ask, when notes are due, or when the meeting ends

For Apple silicon Macs. Requires Claude Code.

## Install

Needs an Apple silicon Mac with macOS 14.4 or later, and [Claude Code](https://claude.com/claude-code) logged in.

```
brew install --cask dtanner/tap/otto
```

If Homebrew refuses to load the cask from an untrusted tap, trust it first with `brew trust dtanner/tap`, then install again.

This installs `Otto.app` and the `otto` command. To upgrade later: `brew update && brew upgrade --cask otto`.

Otto was called Meeting Assistant, with a `meet` command, until version 0.6.0. `brew upgrade` moves an install to the new name; the command is `otto` from then on. The first run moves `~/.config/meeting-assistant` to `~/.config/otto`. Permissions carry over, because the app keeps its bundle ID. If **Start at Login** was on, check it is still on in the menu.

### First-time setup

Do this before a real meeting:

1. Open Otto once from Applications, so macOS asks its "downloaded from the Internet" question. A speech bubble appears in the menu bar: your [recent summaries](#reading-summaries).
2. Trust the meetings folder, so Claude Code doesn't ask about every new meeting: run `mkdir -p ~/Meetings && cd ~/Meetings && claude`, accept, and quit. If you set [`meetingsDir`](#settings), trust that folder instead.
3. Run `otto start "setup"` and allow the [permissions](#permissions) macOS asks for. The first start also downloads about 1 GB of speech models into `~/Library/Application Support/FluidAudio/Models` and compiles them, which takes a few minutes; the terminal shows how far it got.
4. Say a few words, then type "end the meeting" to Claude. Your words should be in the transcript and `summary.md` in the new folder under `~/Meetings`.

Ctrl-C during the download stops it, and the next start downloads what is missing. Only one meeting starts at a time: a second `otto start` while the first is still downloading says so and stops.

In a call, keep the Slack huddle or Teams meeting open in its own window, because speaker names are read from it.

### From source

Also needs Xcode with Swift 6.2 or later and Python 3.

```
meetcap/scripts/build-app.sh
mkdir -p ~/.local/bin && ln -s "$PWD/otto/otto" ~/.local/bin/otto
```

The second line needs `~/.local/bin` on your PATH. The build script signs with your Developer ID or Apple Development certificate, or the identity in `MEETCAP_SIGN_IDENTITY`. With none of them it signs ad-hoc, and macOS asks for every permission again after each build.

### Permissions

All are in System Settings > Privacy & Security, granted to Otto, not to the terminal.

| Permission | Used for | Without it |
|---|---|---|
| Microphone | Your side | Capture does not start |
| Screen & System Audio Recording (System Audio Recording Only) | The call's side | No `Speaker N` lines, and a warning in `meetcap.log` |
| Accessibility | Names from the Slack huddle or Teams meeting window | Speakers stay `Speaker N` until you name them |
| Notifications | Asking whether to end a meeting you may have forgotten | No reminders |

## Running a meeting

- `otto start "purpose"` records into a new folder under `~/Meetings` and opens Claude in this terminal. The purpose is optional. `--model` overrides the default model; anything after `--` goes to `meetcap listen`
- If the meeting is about one repo, run `otto start` inside it, or pass the folder from anywhere: `otto start --folder ~/code/billing`, or the name of a [saved folder](#saved-folders). Claude then runs in that folder, as if you had opened it there: with its `CLAUDE.md`, skills, agents, MCP servers, hooks and permission rules. It takes questions about the code to mean that folder. The meeting files still go to `~/Meetings`. The model and auto mode are Otto's. If Claude Code has never been used in the folder, it first asks whether you trust it
- Such a session hears other people, and anyone near your microphone can say "Hey Otto". Claude is told to have you confirm by typing before anything others can see or that is hard to undo, but an action the folder's permission rules allow runs without a prompt, so think twice about a folder that allows a lot
- Without a folder, Claude runs in the meeting's own folder and can still read everything in `codeDirs`
- To end the meeting, type "end the meeting" to Claude or say "Hey Otto, end the meeting". Claude stops the recording and writes `summary.md`
- Quitting Claude while recording asks whether to end the meeting. Enter ends it and writes the summary; `n` keeps recording. Closing the terminal window ends it too
- If you may have forgotten a meeting, a notification offers **End meeting** and **Keep recording**: 2 minutes after the Teams or Slack call ended, after 15 minutes without speech, and after 3 hours, then every hour. Ignoring it keeps recording; a meeting never ends by itself. If you had quit Claude, run `otto finish` after **End meeting** to get the summary
- `otto stop`, from another terminal, also ends the recording and waits for `summary.md`. Leave the Claude session open until then; if you closed it, `otto finish` writes the summary
- `otto resume` reopens Claude if you closed it while recording
- `otto status` says whether a meeting is being recorded
- `otto version` prints the version, and the folder if it is running from a checkout

Claude answers asks, keeps `notes.md`, and runs in Claude Code's auto mode: its own commands, notes and web search run without asking, and the auto-mode classifier decides on everything else. To name a speaker, say "Hey Otto, that was Priya", or "the one who talked about the backfill is Priya".

### From a Claude session you already have

`/otto` attaches the Claude Code session you are in to a meeting, so it answers with everything it already knows. Install it once:

```
otto skill install
```

This links `/otto` and [`/otto-recall`](#past-meetings) into `~/.claude/skills` and offers to add two things to `~/.claude/settings.json`: permission rules, so the session doesn't stop at a prompt during a meeting or a recap, and a `SessionEnd` hook, which tells you if you close the session while its meeting is still recording. Claude Code labels that message "failed"; nothing went wrong. To remove it all, delete `~/.claude/skills/otto` and `~/.claude/skills/otto-recall`, the rules and the hook.

- `/otto` or `/otto purpose` starts recording, or joins the meeting already being recorded. The meeting files go to `~/Meetings` as usual, and the session stays in its own directory
- One session at a time answers and writes the notes and summary: the last one attached. The one before can still answer questions about the transcript when you type them, and quitting it doesn't affect the meeting
- If you quit the attached session, recording goes on. `otto resume` reopens that session and listens again at once (after `claude --resume` it listens only once you type something), `/otto` attaches another, and `otto finish` ends the meeting and has that session write the summary
- After `/clear` in the attached session, type `/otto` again
- After the summary the session goes on as before

The session keeps its own model, permission mode, permissions and hooks. It reads what other people say, and anyone near your microphone can say "Hey Otto", so think twice in a session that may do a lot without asking. Asks and notes run on the session's own model with its whole context, which can cost more than a meeting session.

### From the menu bar

**Start Meeting** in the menu bar opens a terminal and starts a meeting there:

- **No Folder**, when it isn't about any one folder
- a saved folder, by its name
- a **Recent** folder: up to 8, from your past meetings and then from where you used Claude Code most in the last 30 days
- **Choose Folder…**, for any other. Tick **Keep in the Start Meeting menu** there to save it

Such a meeting has no purpose typed in, so it is listed by the heading of its summary.

Claude runs in the folder you pick, see [Running a meeting](#running-a-meeting). For the Recent list, the menu reads `~/.claude/history.jsonl`, Claude Code's list of your prompts, and uses only the folder, session and time of each. Temporary folders and Claude's worktrees are left out.

#### Saved folders

**Remove Folder** takes one off the menu; the folder itself and its meetings stay. In a terminal, `otto folder add "Billing" ~/code/billing` and `otto folder remove "Billing"` do the same. They are in the [config file](#settings), which **Open Config File** opens:

```json
{
  "folders": [
    { "name": "Billing", "path": "~/code/billing" }
  ]
}
```

#### Another terminal

The terminal is Terminal, unless `terminal` in the config file says otherwise. It is a command and its arguments, in which `{script}` stands for the script to run, `{folder}` for the meeting's folder (the home folder if it has none) and `{name}` for its name:

| Terminal | `terminal` |
|---|---|
| iTerm | `["open", "-a", "iTerm", "{script}"]` |
| Montty, in a new tab | `["/Applications/Montty.app/Contents/MacOS/montty", "tab", "new", "--focus", "--name", "{name}", "--dir", "{folder}", "--", "{script}"]` |

Montty 0.6.5 and earlier open tabs only for a program running inside Montty. If the command fails, the meeting starts in Terminal.

## Reading summaries

The speech bubble in the menu bar lists the 10 most recent meetings that have a summary. Pick one to read it, with its notes on a second tab if there are any. The window can copy the page as Markdown or show the file in Finder. **Open Meetings Folder** has the older ones.

Opening Otto from Applications starts the menu. If it is already running, that opens the menu on screen, which helps when a full menu bar hides the icon. Turn on **Start at Login** in it to keep it there. After an upgrade, quit it and open Otto again to get the new version. It runs separately from recording, so quitting it doesn't affect a meeting.

## Past meetings

`otto` answers questions about past meetings from their files, with no Claude call, so it is quick and gives the same answer every time. Each command takes `--since` and `--until` (`today`, `yesterday`, `monday`, `3d`, `12h`, `2w`, `2026-12-15`), `--with NAME`, `--folder` (a saved folder's name, a path, or the folder's own name) and `--json`, for other tools and skills.

- `otto list --since monday --with Ted` lists meetings, one line each, starting with the folder name
- `otto search backfill --since 2w` prints the lines that contain the words, from transcripts, summaries and notes, with the lines around them. `--in summary,notes` leaves transcripts out; `--regex` takes a pattern. It says which meetings' transcripts were already [purged](#what-is-kept)
- `otto show billing-sync` prints a meeting's summary and its items. The meeting is any part of its folder name or title, or `last`. `otto show billing-sync --transcript --from 19:34 --to 19:40` prints part of its transcript
- `otto items --open --mine --since 3d` lists decisions, action items and open questions across meetings, each with a short id. `--owner Ted` and `--kind action` narrow it. A meeting still being recorded is included, from its notes
- `otto item a3f2c1 done` closes an item; `dropped`, `ticket JIRA-123` and `open` also work. Statuses are kept in `.otto/items.json` in the meetings folder, on this Mac only
- `otto reindex` gives meetings from before version 0.7.0 an `items.json`, from the headings of their summary

At the end of a meeting Claude writes `items.json` next to `summary.md`. `--mine` means the items whose owner is your `userName`; [`aliases`](#settings) in the config file tell it that "Teddy" is Ted. A first name already matches the full name.

`/otto-recall`, installed by `otto skill install`, is a skill on top of these commands. Ask in any Claude Code session: "I had a meeting with Dan yesterday, what did I say I'd do?", or "/otto-recall recap since monday" for a recap page of the open items, grouped and with duplicates merged. The page is in `recaps` in the meetings folder and opens in the browser. To act on it, name the ids in the session: "make stories for a3f2c1 and b71c00". The skill only reads meetings; it never starts a recording.

## What is kept

`otto start` and `otto stop` delete the raw files of meetings older than 7 days (`retentionDays`): `transcript.txt`, `asks.txt` and `meetcap.log`, which repeats the transcript. They go even if the meeting never got a summary. `summary.md`, `items.json`, `notes.md` and `speakers.json` stay, so `otto search` finds only summaries and notes in older meetings. To search transcripts further back, raise `retentionDays`. Only folders made by `otto start` are touched. Nothing is deleted between meetings, so after a long break old transcripts remain until the next start.

Claude Code keeps its own record of each session under `~/.claude/projects`, including the transcript lines Claude read. With `/otto` they are part of the session you attached. The purge does not touch it; Claude Code deletes it after 30 days by default (`cleanupPeriodDays` in its settings, which applies to all your sessions).

## Settings

`~/.config/otto/config.json`. Every key is optional, and `"/Applications/Otto.app/Contents/MacOS/meetcap" config` prints the ones in effect.

| Key | Default | |
|---|---|---|
| `userName` | First name of the macOS account | Labels your lines in the transcript |
| `aliases` | `{}` | Other names of the same people, for `--with`, `--mine` and `--owner`: `{"Ted": ["Teddy"]}` |
| `wakePhrases` | `["Hey Otto"]` | Add the spelling you see in the transcript if yours is missed |
| `hotkey` | `"ctrl+opt+o"` | Modifiers and a key joined by `+` |
| `callApps` | Teams and Slack | Bundle IDs, helpers included |
| `notesIntervalMinutes` | `10` | `0` turns notes ticks off |
| `callEndedReminderMinutes` | `2` | Ask to end the meeting this long after the call ended. `0` turns it off |
| `quietReminderMinutes` | `15` | Ask after this long without speech. `0` turns it off |
| `longMeetingReminderHours` | `3` | Ask after this long, then every hour. `0` turns it off |
| `meetingsDir` | `"~/Meetings"` | Where meetings are kept, read by `otto` and the menu bar app. A full path; `~` is your home folder. In `~/Documents` or another synced folder, iCloud or the sync app uploads the transcripts, and macOS may ask the first time Otto opens it. Existing meetings are not moved |
| `retentionDays` | `7` | Days to keep raw files |
| `defaultModel` | `"claude-opus-5-5"` | Model of the meeting session |
| `codeDirs` | `["~/code"]` | Folders Claude may read without asking. A `CLAUDE.md` directly in one of them is loaded at the start |
| `folders` | `[]` | [Saved folders](#saved-folders) in the Start Meeting menu |
| `terminal` | `["open", "-a", "Terminal", "{script}"]` | How the menu [opens a terminal](#another-terminal) |
| `micChannel` | `1` | Only with `--no-echo-cancel` |

## Troubleshooting

`meetcap.log` in the meeting folder is the first place to look.

- **"macOS does not let Otto record into a cloud-synced folder".** Dropbox, Google Drive, OneDrive and iCloud Drive folders are protected, and macOS refuses before Otto can ask for access. Set [`meetingsDir`](#settings) to a folder outside them
- **No `Speaker N` lines.** Check the system audio permission. If it is granted, run `meetcap processes` during the call and check that the app playing audio is in `callApps`
- **No `Dan:` lines.** Check the default input device in System Settings > Sound. If the Mac switches audio devices mid-meeting, the mic restarts by itself within a few seconds and the log says so
- **Speakers have no names.** Keep the huddle or meeting open in its own window. Names need several turns of speech before they are written. Teams names are read only when Teams is in English
- **macOS keeps asking for a permission that is already on.** The entry was saved for a differently signed build, and switching it off and on does not replace it. For Accessibility, run `tccutil reset Accessibility com.dantanner.meetcap`, then start again and allow it
- **Two people share a number.** Diarization holds at most 4 speakers on the call
- **The hotkey does nothing.** Another app may own it; pick a different `hotkey`
- **No reminders.** Turn on Otto in System Settings > Notifications; choose the persistent style there to keep them on screen. A Focus, or sharing your screen, can hide them
- **`otto stop` finds no summary.** The Claude session was closed or is waiting at a prompt. Once it is closed, `otto finish` writes the summary from the transcript

`meetcap` in this file means the recording program inside the app: `"/Applications/Otto.app/Contents/MacOS/meetcap"`, or `"meetcap/dist/Otto.app/Contents/MacOS/meetcap"` when built from source.

## Call audio

`meetcap listen` transcribes two streams into one `transcript.txt`:

- `Dan:` lines from the microphone
- `Speaker 1:`, `Speaker 2:`, … lines from Teams and Slack, captured with a Core Audio process tap (macOS 14.4+) and split by speaker with on-device diarization (Sortformer, up to 4 speakers). No virtual audio device and no change to the output device are needed. `--no-diarize` labels all call lines `Call:` instead

The first run asks to allow Otto under System Settings > Privacy & Security > Screen & System Audio Recording (System Audio Recording Only). Without it the tap hears silence, and meetcap logs a warning when a tapped app is playing but nothing comes through.

Speaker names come from the Slack huddle or Teams meeting window: while someone talks, the app highlights their tile, and meetcap matches that to `Speaker N` and writes the name to `speakers.json` next to the transcript. This needs System Settings > Privacy & Security > Accessibility for Otto. Keep the huddle or meeting open in its own window. `--no-names` turns it off; `meetcap huddle --watch 15` shows what meetcap can read.

`meetcap processes` lists every app Core Audio sees as an audio client, with bundle IDs. Use it to check the IDs on a new machine or a new build of Teams, and pass them with `--call-apps` (a bundle ID also matches its helpers, such as `com.tinyspeck.slackmacgap.helper`).

Speakers work: echo cancellation (Apple voice processing on the mic) removes whatever the Mac plays, the call included, from the mic signal before transcription, and keeps your voice when you talk over the call. `--no-echo-cancel` turns it off. As a backstop, meetcap also drops a mic line when most of its words match call speech from the same moment (`--keep-bleed` turns this off).

Start Otto before joining the call. Echo cancellation reconfigures the mic and speakers when it starts, and a call that is already running sometimes stays choppy afterwards, both ways, until you leave and rejoin. Otto warns at start when Teams or Slack is already in a call. While Otto runs, macOS also plays other apps about 8 dB quieter; that is the least ducking Apple's echo cancellation allows.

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

## Development

See [docs/PLAN.md](docs/PLAN.md) for the design and build status.

`just check` runs the tests, SwiftLint and a build, the same as CI. `just install-hooks` runs it before every commit.

### Running a local build

A checkout and an installed release can sit side by side. Each `otto` starts the app it belongs to, so run the one in the checkout by its path:

```
just run "trying a change"
just stop             # from another terminal
just otto status      # any other otto command
```

`just run` builds, then runs `otto/otto start` with its meetings in `Meetings/` in the checkout, which git ignores, or in `/tmp/otto-meetings` if the checkout is in a cloud-synced folder such as Dropbox. `just clean` removes the build output and `just clean-meetings` those meetings.

Plain `otto` is the installed release (`which otto` shows which copy that is). `otto/otto`, its prompts and the skill are used as they are, so only Swift changes need `just build`. Don't build while a local build is recording, since it replaces the app. A menu bar app running from the checkout is restarted by the build.

- Both copies share `~/.config/otto/config.json` and its meetings folder, so only one can record at a time. `just run`, `just stop` and `just otto` keep test meetings apart by setting `MEET_ROOT`, an absolute path that wins over `meetingsDir`. Set it yourself before starting `claude` to try `/otto`. Don't record with both at once: they would compete for the hotkey
- Local builds share the release's permissions only when signed with the same team's Developer ID certificate, which the build script prefers. With another certificate, macOS treats them as a different app and may ask again when you switch
- To test the transcription alone, without a microphone or Claude: `swift run --package-path meetcap meetcap listen --input <audio file> --out /tmp/transcript.txt`

### Releasing

`just bump` (next patch) or `just bump 0.2.0`, from an up-to-date `main`. It drafts release notes with Claude, asks before publishing, then pushes a version tag. The tag makes GitHub Actions build, sign and notarize a DMG, publish the GitHub release and update the cask in [dtanner/homebrew-tap](https://github.com/dtanner/homebrew-tap). If a release fails for a reason outside the code, use "Re-run failed jobs" on GitHub; otherwise fix it and bump again.

## License

MIT
