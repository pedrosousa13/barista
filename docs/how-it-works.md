# How Barista works

Details behind the README. Read this when Barista says "waiting" and you think it is wrong.

## Detection

- **Power** uses [`IOPMAssertionCreateWithName`](https://developer.apple.com/documentation/iokit/1557134-iopmassertioncreatewithname), the same call `caffeinate` makes. Barista holds one system-sleep assertion and, when the screen switch is on, one display-sleep assertion.
- **Turn detection** estimates activity from the CPU an agent and the processes it started use, and from recent transcript writes. The agent's own CPU counts from 4% of a core; the processes it started count once they average a fifth of a core over 30 seconds, so brief helpers such as a status line do not. Claude Code gets the most direct signals. A shell command the session started and that is still running (a long tool call, or a job it put in the background and will come back to) counts as working once it is 15 seconds old, while its processes keep using CPU (at least 5 CPU-seconds every 10 minutes), for at most 3 hours. Otherwise Barista uses Claude's own busy or idle status from `sessions/<pid>.json` in its config directory when that file exists, else the write time of that session's transcript, else the newest transcript in its project folder when no other watched agent shares that folder. Codex CLI uses the write time of its rollout transcript under `~/.codex/sessions` from the last 3 days, matched by folder, when no other watched agent shares that folder. Other agents use CPU activity. Both signals can miss long, quiet steps. A short sticky window keeps brief pauses from changing the state repeatedly.
- **Attribution** names each session from Claude Code's own session record, else a cleaned-up folder name. When Claude only made that name from the folder, Barista shows the newest title in the session's transcript instead (a `/rename` title, or Claude's own summary title, the one terminals such as Rex show). The app it runs in is the nearest parent process that is a GUI app. Barista steps over root-owned processes in between (the `/usr/bin/login` that Ghostty and Rex start shells through), and names a background helper app by the app it belongs to (Rex Server as Rex). Agent CLIs that an app ships in its own bundle, such as the Codex in ChatGPT.app, count like any other install. Each Claude process is read from its own `CLAUDE_CONFIG_DIR`, so several accounts on one Mac work without setup; a non-default account is labeled (`personal` for `~/.claude-personal`). The row also names the command a running shell job is busiest with (`xcodebuild running`). Claude Code's daemon, its unclaimed background workers and its bundled tools, and the Codex app server's supervisor, are not counted as sessions. A background worker that a session has claimed counts like any other session.

The engine lives in `BaristaCore` and is covered by unit tests, including an integration test that creates a real assertion and confirms macOS lists it via `pmset -g assertions`. App tests hold a scan open to check that Pause, timers, the screen switch, and rule changes survive its completion. The awake ledger records confirmed system holds, including when macOS refuses a requested hold.

```bash
make test
```

## Limits

Known gaps, stated here so you do not find them the hard way:

- Working and waiting are estimates. A long network wait, or a tool call whose processes average under a fifth of a core over 30 seconds, can read as waiting: for Claude Code after about 2.5 minutes without a transcript write, for agents watched by CPU within seconds. A busy background process an agent started, such as a dev server or a watcher, keeps that session working while it uses CPU. Multiple watched agents in one directory use CPU activity only, unless Claude Code reports which session each one is. Use a manual hold when a long unattended job must stay awake.
- When nothing is watched (no agent or batch process, and nothing holding the Mac awake), Barista checks every 30 seconds instead of every 5, so a newly started agent or batch process can take up to 30 seconds to appear, and a batch process that ends sooner may never be seen. When every session is waiting, Barista checks every 10 seconds, so a new turn can take that long to show. Opening the popover checks at once.
- Closing the lid on battery sleeps the Mac, by design. Lid open or clamshell mode are the supported shapes.
- Other apps' holds are listed, not counted: they do not change Barista's own decision, and Barista cannot release them.
- A Codex session resumed from a transcript older than 3 days falls back to CPU activity.
- Notifications follow the working-to-waiting estimate, so a long quiet tool call can send an early "waiting for you".
- Session names and the busy or idle status come from `sessions/<pid>.json`, a file Claude Code writes for itself, not a documented interface. If it changes, Barista falls back to folder names and the CPU and transcript signals. A Claude Code process stuck in busy keeps reading as working.
- A background command Claude Code starts, such as a dev server or a watcher, keeps that session working while it uses at least 5 CPU-seconds every 10 minutes, up to 3 hours, even when Claude itself is idle. A busy idle server can still hold for the full 3 hours; a quiet job, such as one that sleeps between checks, can stop counting after 10 minutes. Other agents' shell commands are not tracked this way yet.
- A Codex app server (the one T3 Code runs) hosts every thread in one process. Barista shows it only while one of its threads writes a transcript, named after that thread's folder, or "N Codex threads" when several are active. Its threads waiting for you are not listed, and its helper processes (codex-code-mode-host, codex-exec-server) never count.
- Apple Silicon only, macOS 13+.
