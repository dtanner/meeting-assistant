# Otto

Otto, a local live-meeting assistant (called Meeting Assistant, with a `meet` command, until version 0.6.0): Swift capture + on-device ASR/diarization (FluidAudio) → transcript file; Claude Code wakes only on triggers (hotkey, wake phrase, 10-min notes tick, stop).

- The plan, decisions and phase checklist are in `docs/PLAN.md`. Read it at the start of each session, work on the first unchecked phase and tick items off as they're done.
- Don't change a recorded decision without asking Dan first.
- Commit at the end of each phase only when Dan says to.
- Changes go through pull requests: commit on a branch, push it and open a PR with `gh pr create`. Never commit or push to `main` directly; the one exception is `just bump`, which commits the version change to `main` itself.
- Never commit audio, transcripts or meeting folders.
- Never use the word "copilot" for this project or its tool, in docs, code, prompts or replies. Say Otto or "meeting assistant".

## Build, run, test

- `just check` runs tests, lint and a build, the same as CI. Run it before committing.
- To try a change, run `just run "purpose"`, which builds and starts a meeting with the checkout's copy, kept apart from real ones. Plain `otto` may be the installed Homebrew release, which doesn't have your change. Details are in `README.md` under "Running a local build".
- Don't run `just build` or `just check` while a local build is recording; they replace the running app.
- `just bump` publishes a public release.
