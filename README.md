# Barista

Keeps your Mac awake while your AI coding agents work. Lets it sleep once they are all waiting on you.

<p align="center"><img src="assets/hero.png" width="520" alt="Barista popover: agent sessions marked working or waiting, keep-awake controls below"></p>

You start Claude Code in one terminal, Codex in another, and walk away. If the Mac sleeps, the agents stall. If you run `caffeinate`, the Mac stays up all night after they finish. Barista watches the agents and holds the Mac awake only while one of them is working. Ten minutes after the last one stops, it lets go.

It needs no password, no root, and no hooks in your agents. It reads the process list and the transcript files the agents already write, and makes the same call `caffeinate` makes.

## What you get

- A menu bar icon with the number of agents working right now. Pick Demitasse, Classic cup, Milk jug, Takeaway or From above.
- Each session by name, marked working or waiting for you. Click one to bring its app forward.
- A notification when an agent that worked for a minute or more stops and waits for you.
- Manual holds for 30 minutes up to 8 hours, or until you turn them off. A checkbox keeps the screen on too.
- Pause for 30 minutes, an hour, 2 hours, or until you resume.
- A list of other apps holding the Mac awake, like a stray `caffeinate` or an Xcode test run.
- On battery at 20% or less, Barista drops every hold until you plug in.
- A Settings window (gear button or ⌘,) for Open at login, notifications, the menu bar icon and which agents to watch.
- Links for scripts: `open -g "barista://hold?minutes=60"`. Also `hold`, `release`, `pause?minutes=30`, `resume`, `screen?on=1`, and `settings`.
- A daily line that says how long it kept the Mac awake and how often it let go.

Claude Code and Codex CLI get transcript-based detection. Gemini CLI, Copilot CLI and opencode are detected by CPU use. Rows only show for agents installed on your Mac.

## Install

```bash
brew install --cask pedrosousa13/tap/barista
```

Signed and notarized. Apple Silicon, macOS 13 or later.

To build it yourself, you need Xcode 15 or later:

```bash
git clone https://github.com/pedrosousa13/barista.git
cd barista
make run
```

## Compared with other tools

`caffeinate`, [Amphetamine](https://apps.apple.com/us/app/amphetamine/id937984704), [KeepingYouAwake](https://github.com/newmarcel/KeepingYouAwake) and [Caffeine](https://www.caffeine-app.net/) hold the Mac awake when you tell them to. None of them can tell an agent that is working from one that is waiting for you.

[Adrafinil](https://github.com/kageroumado/adrafinil) can. It installs hooks into each agent and uses root to keep a closed lid awake. Pick it if you want the lid shut. Barista guesses from the outside instead, so it installs nothing, and it is sometimes wrong.

## Limits

- Working and waiting are estimates. A long tool call that uses little CPU can read as waiting. Use a manual hold for a long unattended job.
- Closing the lid on battery sleeps the Mac. Leave it open, or use clamshell mode with power and an external display.
- When nothing is running, Barista checks every 30 seconds, so a new agent can take that long to show up.

The full list, and how detection works, is in [docs/how-it-works.md](docs/how-it-works.md).

## Development

```bash
make test
```

The engine is in `Sources/BaristaCore` and has unit tests, including one that creates a real power assertion and checks that `pmset` lists it.

## Credits

Barista started as a fork of [Crema](https://github.com/karanb192/crema) by Karan Bansal. The power engine and turn detection come from Crema.

## License

MIT. See [LICENSE](LICENSE).
