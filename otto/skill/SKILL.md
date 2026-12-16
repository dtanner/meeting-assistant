---
name: otto
description: Attach this session to a live meeting, so it hears the conversation and answers "Hey Otto". Starts recording if no meeting is running. For past meetings, use /otto-recall.
argument-hint: "[purpose]"
disable-model-invocation: true
allowed-tools: Bash("${CLAUDE_SKILL_DIR}/otto" attach *) Bash(otto tail *) Bash(otto watch) Monitor(otto watch)
---

Attach this session to a meeting.

Purpose, if the user gave one: $ARGUMENTS

If that is empty, write one yourself: two to six words on what this session has been about. Leave the argument out only if this is the session's first message.

Run this with the Bash tool and a timeout of 600000, since a first start downloads speech models:

```
"${CLAUDE_SKILL_DIR}/otto" attach --cwd "${CLAUDE_PROJECT_DIR}" "<purpose>"
```

If a meeting is already being recorded, it joins that one, keeps that meeting's purpose, and takes over from the session that was answering.

If it fails, tell the user why in one line and stop. Otherwise it prints the instructions for the meeting: follow them from their Start section on, and keep following them until the meeting ends.
