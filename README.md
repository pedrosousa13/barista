# Barista

Keeps your Mac awake while your AI coding agents work. Lets it sleep once they are all waiting on you.

Website: [barista.pedrosousa.me](https://barista.pedrosousa.me)

<p align="center"><img src="assets/hero.png" width="520" alt="Barista popover: agent sessions marked working or waiting, keep-awake controls below"></p>

You start Claude Code in one terminal and Codex in another, then walk away. If the Mac sleeps, the agents stall. If you run `caffeinate`, the Mac stays up all night after they finish. Barista holds the Mac awake only while an agent is working, and lets go ten minutes after the last one stops.

It needs no password, no root, and nothing installed into your agents. It reads the process list and the transcripts the agents already write, then makes the same system call `caffeinate` makes.

## What it does

- The menu bar icon shows how many agents are working. You can pick its shape in Settings: Demitasse, Classic cup, Milk jug, Takeaway or From above.
- The popover lists each running session by name, working or waiting. Click a session to bring its app forward.
- When an agent that worked for at least a minute starts waiting for you, Barista can send a notification.
- You can hold the Mac awake yourself, from 30 minutes to 8 hours or until you turn it off, with the screen on or off.
- Pause stops Barista for 30 minutes, an hour, 2 hours, or until you resume.
- Barista also lists other apps holding the Mac awake, such as a forgotten `caffeinate` or an Xcode test run.
- On battery at 20% or less, it drops every hold until you plug in.

Settings (the gear button, or ⌘,) has Open at login, notifications, the icon, updates, and a switch for each agent.

Scripts can drive it with links such as `open -g "barista://hold?minutes=60"`. The others are `hold`, `release`, `pause?minutes=30`, `resume`, `screen?on=1`, `open` and `settings`.

Claude Code and Codex CLI are detected from their transcripts. Gemini CLI, Copilot CLI and opencode are detected from CPU use.

## Install

```bash
brew install --cask pedrosousa13/tap/barista
```

Signed and notarized. Apple Silicon, macOS 13 or later. Barista updates itself (Sparkle), and `brew upgrade` works too.

To build it yourself you need Xcode 15 or later:

```bash
git clone https://github.com/pedrosousa13/barista.git
cd barista
make run
```

## Compared with other tools

`caffeinate`, [Amphetamine](https://apps.apple.com/us/app/amphetamine/id937984704), [KeepingYouAwake](https://github.com/newmarcel/KeepingYouAwake) and [Caffeine](https://www.caffeine-app.net/) hold the Mac awake when you tell them to. None of them can tell an agent that is working from one that is waiting for you.

[Adrafinil](https://github.com/kageroumado/adrafinil) can. It installs hooks into each agent and uses root to keep a closed lid awake. Pick it if you want the lid shut. Barista watches from the outside instead. It installs nothing, and it is sometimes wrong.

## Limits

- Working and waiting are estimates. A long tool call that uses little CPU can read as waiting. Use a manual hold for a long unattended job.
- Closing the lid on battery sleeps the Mac. Leave it open, or use clamshell mode with power and an external display.
- When nothing is running, Barista checks every 30 seconds, so a new agent can take that long to show up.
- When every session is waiting, Barista checks every 10 seconds, so a new turn can take that long to show.

The full list, and how detection works, is in [docs/how-it-works.md](docs/how-it-works.md).

## Development

```bash
make test
```

The engine lives in `Sources/BaristaCore`. Its tests include one that creates a real power assertion and checks that `pmset` lists it.

## Credits

Barista started as a fork of [Crema](https://github.com/karanb192/crema) by Karan Bansal. The power engine and turn detection come from Crema.

## License

MIT. See [LICENSE](LICENSE).
