# Rex Lights

[![Latest release](https://img.shields.io/github/v/release/rampagege/rex-lights)](https://github.com/rampagege/rex-lights/releases)
[![License: MIT](https://img.shields.io/github/license/rampagege/rex-lights)](LICENSE)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white)
[![Requires Rex](https://img.shields.io/badge/requires-Rex-6f42c1)](https://www.superlogical.com/rex)

**English** · [简体中文](README.zh-CN.md)

**See what your AI coding agents are doing without switching windows.** A floating light bar, menu bar icon and desktop pet for macOS that show, live, which agents in [Rex](https://www.superlogical.com/rex) (Claude Code, Codex or any program that reports its status) are working, waiting for your approval, finished or failed. Hover a light to see that agent's terminal and answer its prompt right there. Agents on the other machines Rex is connected to show up too.

> An unofficial companion app: not made by or affiliated with Superlogical, the makers of Rex.

<p align="center">
  <img src="docs/media/bar-en.webp" width="720" alt="The light bar and Rexy the pet: agents working, one asking for approval, one finishing, one failing">
</p>

One light per agent, and its color is the agent's state:

| Light | Means |
| --- | --- |
| 🟠 Amber, blinking | **Needs you**: approval, an answer or a login (`blocked`) |
| 🔴 Red, breathing | Failed (`error`, in the last 2 hours and not seen yet) |
| 🔵 Blue, flowing | Working (`working`; shows a progress bar when the agent reports one) |
| 🟢 Green, steady | Just finished (`done`, in the last 30 minutes and not seen yet) |
| ⚪ Dim grey | Idle, or a result you've already seen ("Mark All as Seen" shows how many are left) |

## What you get

Each part can be turned off in Settings.

- **Light bar**: one light per agent, with a divider between sessions. Agents that Claude Code runs in the background share their pane's light, which takes the most urgent state among them; hovering lists them. You can change its overall size (75–200%, text included), how long the lights are (they get shorter when there are many agents) and how thick.
- **Caption**: to the right of the lights it scrolls the most urgent agent's state, title and latest message. When anyone needs you, it cycles through just those.
- **Menu bar icon** <img src="docs/media/menubar.png" width="61" alt="Menu bar icon: one agent needs you" align="absmiddle">: a small light bar in the menu bar's own color, lit while any agent works or waits and dim when all are idle. When something wants you, a colored badge on its corner and a count beside it show the most urgent: needs you (amber), failed (red) or just finished (green). Struck through means Rex isn't connected. Hover it for every count.
- **Desktop pet**: its mood follows the most urgent state: sleeping, working, hopping with a "!", failed, happy, offline. Click it to jump to the agent that needs you most. Built in are Rexy (the default), Orange Cat, Glimmer, Inko, Beep and Glowblob, and you can [make your own](#custom-pets).
- **Screen previews**: hover a light to see the agent's terminal; when it asks for approval, its numbered options become buttons.
- **Overview**: the grid button or ⌥` shows every agent's screen at once, like a wall of camera feeds.
- **Keyboard**: optionally enable 1–9 on hover in Settings → Screen Previews. In the overview, Tab filters by state, arrows pick a screen, Return jumps, 1–9 answer; ⌥⇧` jumps to the agent that needs you (again for the next one).

<table>
  <tr>
    <td width="50%"><img src="docs/media/preview-en.webp" alt="Hovering a light that needs approval: the agent's screen, and its numbered prompt as buttons"></td>
    <td width="50%"><img src="docs/media/overview-en.webp" alt="The overview: a wall of equal tiles, each labelled with its session and tab, the one waiting on you first with its answers"></td>
  </tr>
  <tr>
    <td align="center">Hover a light: its screen, and its prompt as buttons</td>
    <td align="center">The overview: every agent's screen at once</td>
  </tr>
</table>

<p align="center">
  <img src="docs/media/pets.webp" width="900" alt="The built-in pets at work: Rexy, Orange Cat, Glimmer, Inko, Beep and Glowblob">
</p>

The app follows the system language: Chinese on a Chinese system, English otherwise. Settings → General → Language switches it right away, and the MCP server follows the same setting.

## Install

You need macOS 14 or later and [Rex](https://www.superlogical.com/rex).

**One-line install (Terminal):**

```sh
curl -fsSL https://raw.githubusercontent.com/rampagege/rex-lights/main/scripts/install.sh | sh
```

The script downloads the latest `RexLights-<version>.zip` from [Releases](https://github.com/rampagege/rex-lights/releases), verifies its bundle identifier, version and signature, installs `Rex Lights.app` into `/Applications` (or `~/Applications` if `/Applications` isn't writable), clears any quarantine flag and opens it.

**Manual install:**

1. Download `RexLights-<version>.zip` from [Releases](https://github.com/rampagege/rex-lights/releases), unzip it and drag `Rex Lights.app` into Applications.
2. The app has a self-signed certificate (it isn't notarized by Apple), so macOS stops the first launch. Click **Done**, open **System Settings → Privacy & Security**, scroll down, click **Open Anyway** and enter your password. It won't ask again.
   Since macOS 15, Control-click → Open no longer gets past this. You can also clear the quarantine flag in Terminal first: `xattr -dr com.apple.quarantine "/Applications/Rex Lights.app"`.

**Enable Remote Control in Rex:**

In Rex, open **Settings → General** and turn on **Remote Control** (it's off by default). Clicking a light switches Rex to that agent's session, and Rex only takes that from other apps with Remote Control on. Without it a click just brings Rex to the front, and Rex Lights shows a hint by the pointer with a button that opens the setting.

**Updates.** The app checks GitHub Releases by itself (Settings → General → Updates, on by default). When a new version is out, **Update to … and Relaunch** appears at the top of its menu, and Settings → General shows the release notes. An update is installed only if it carries a valid signature from the release key, is Rex Lights itself at the advertised version and passes the code signature check; the app then swaps itself out and opens again.

## Using it

- **Hover a light** to see that agent's screen live (the bottom of its terminal) without switching to it. Cards show the project folder the agent works in.
- **Hover the caption or the pet** for a list grouped by session. Waiting and failed agents appear first. Rows show the project folder when available, otherwise the tab. The order stays fixed until you reopen the list.
- **Settings → Sounds** lets you choose or mute each alert. If several arrive together, the first enabled sound plays in this order — needs you, failed (Basso by default), finished, only background work left.
- **Only background work left** means an agent, mostly Claude Code, has replied but shells, monitors or subagents it started are still running. The light stays on "working"; the sound tells you the reply is there. It's the "finishes" sound until you pick another, or None. Codex reports "done" as soon as it replies, so the "finishes" sound covers it. Antigravity doesn't report the difference, so it only sounds once everything is done, unless you turn on **Also for Antigravity, by reading its screen** (off by default; does nothing while this alert has no sound).
- **Other machines**: agents on the machines Rex is connected to (`rex hosts`, say a Mac mini over Tailscale) show up too, with the machine after the session name ("quiet-sierra · mac-mini"). Previews, answers and jumps go to that machine. A machine that can't be reached just drops its lights for the moment.
- **The caption** starts hidden. Hover the bar and a › appears after the lights; click it to show the caption, and the ‹ in the same place hides it again (the same switch as Settings → Light Bar → Show Captions).
- **The grid button** at the right end of the bar, **⌥`**, or **All Agents' Screens…** in the menu opens a full-screen overview, like a wall of camera feeds: every agent one tile of the same size, labelled with its session and tab, the ones that need you first (amber outline, answers over the bottom of the tile), then failed ones. The tiles are as big as fit on one screen, over frosted glass. The buttons at the top (or Tab) show only agents in one state: needs you, working, idle and so on. Esc or ⌥` closes it.
- In **Settings → Screen Previews**, the overview and jump actions each have a **Global shortcut**. Click **Record…**, then press a key with ⌘, ⌥ or ⌃. You can add ⇧. Esc cancels. Choose a preset or Off from the menu, or click Reset to restore the default. If a combination conflicts with the other action or macOS rejects it, your previous setting is kept.
- **Click** a light, a row in the list or a screen to jump to that pane in Rex.
- **Drag** the bar or pet anywhere; the position is remembered. A bar near the left or right edge of a screen grows inward.
- **Right-click** the bar or pet, or click the menu bar icon, for quick switches, Mark All as Seen and Settings… (⌘,). With Show Idle / Seen Agents off, the bar hides those agents and the menu folds them into one line at the end of its list.

**Answering from a preview** (Settings → Screen Previews; can be turned off):

- When an agent is waiting for you (`blocked`), the numbered options at the bottom of its screen (Claude Code's "Do you want to proceed? ❯ 1. Yes …", Codex's approval box) become buttons. Click one to choose it.
- When Codex asks questions without stopping its work, the light turns amber too. Click **Answer 2 questions** to open them in the terminal, then answer them one by one with the same buttons. **Other** takes you to the terminal to type your answer.
- In the overview, pick a screen with the arrows and press 1–9. A message shows which option was sent or why it couldn't be sent.
- **Global number keys on hover are off by default.** Enable them in Settings → Screen Previews. After you hover over the same prompt preview for at least half a second, the corresponding number keys answer the prompt even while you're typing in another app. Move the pointer away to release them.
- With no options there's a reply box instead; Return sends the line to the agent.
- Safety: only a numbered list with a cursor (❯ or ›) right at the bottom of the screen counts. The screen is read again before anything is sent, and nothing is sent if the prompt changed. The cursor is moved with the arrow keys and checked once more to be on the option you clicked before Return is pressed.
- Screens are read once a second, only while a preview is open, and kept in memory only, never on disk. The one exception is off by default: with **Also for Antigravity, by reading its screen** on, and a sound for "only background work left" (its own, or the "finishes" one it follows), the screens of working Antigravity agents are read every two seconds, on this Mac and on the other machines.

**What counts as seen** (a green or red light turns grey):
- You switch to its tab or session in Rex (Rex reports a `size_changed` event when it shows the terminal).
- It finishes in the tab you're looking at, with Rex in front.
- You click its light or list row, or choose Mark All as Seen.
- "Green light lasts" runs out (30 minutes by default).

## Custom pets

A pet is a folder, `~/Library/Application Support/Rex Lights/pets/<name>/`, holding `pet.json` and images (SVG, PNG, GIF or JPG). Change a file and the pet updates at once; the format is described in `README.md` in the same folder.

The built-in pets make good templates. Their files are next to it in `built-in pets/<id>/` (`rexy`, `orange-cat`, `glimmer`, `inko`, `beep`; read-only, rewritten from the app's copy at every launch): copy one, give it a new name and it's yours. Or have Claude read one with the MCP tool `pet_get` and draw from it. Pick a pet and its size in Settings → Pet.

```json
{ "size": 80, "moods": {
    "sleeping": { "frames": ["sleeping-1.svg", "sleeping-2.svg"], "fps": 1.5 },
    "needsYou": { "frames": ["alert.svg"], "motion": "hop" },
    "working": "working.gif" } }
```

There are six moods: `sleeping`, `working`, `needsYou`, `failed`, `happy` and `offline`. A mood you don't draw borrows `sleeping`. The app adds whole-body motion on top (breathe, bob, hop, shake, bounce), so even a single still image moves.

### Have Claude draw one over MCP

The app includes a stdio MCP server (Settings has **Copy MCP Install Command**):

```sh
claude mcp add --scope user rex-lights -- "/Applications/Rex Lights.app/Contents/MacOS/RexLights" mcp
```

Then just ask: "draw me a shiba inu as my desktop pet". The tools:

| Tool | Does |
| --- | --- |
| `pet_list` | Lists the pets and which one is in use |
| `pet_get` | Reads a pet's `pet.json` and files (optionally the SVG sources) |
| `pet_save` | Checks and saves a pet atomically, moves the old version to `_Archive/`, switches to it by default and returns a preview of all six moods |
| `pet_use` | Switches pets |
| `pet_preview` | Renders a preview (each mood on a light and a dark background) |

Without MCP: `RexLights pet-preview NAME out.png` renders a preview, and `REXLIGHTS_PETS_DIR` points the app at another pets folder (for tests).

## Building

You need Xcode (Swift 6) and macOS 14 or later.

```sh
scripts/build-app.sh            # builds build/Rex Lights.app
scripts/build-app.sh --install  # also copies it to ~/Applications and opens it
swift test                      # unit tests
scripts/mcp-smoke.py            # MCP smoke test (temporary pets folder, English; leaves your pets alone)
scripts/readme-media.sh         # records the pictures in this README again (a few minutes)
```

**Releasing** (maintainers): bump `VERSION`, write `docs/releases/<version>.md`, commit, then run `scripts/release.sh`. It runs the tests, builds with the self-signed "Rex Lights release" identity (`scripts/make-signing-identity.sh`, once per Mac), checks that the binary holds no local paths, signs the zip with `~/.config/rex-lights-release/update.key`, tags, pushes and uploads to GitHub Releases. The key isn't in the repository; if it's lost, everyone has to reinstall by hand to get updates again.

## How it works

Rex implements the [Program Status Protocol (OSC 7501)](https://www.superlogical.com/rex/docs/build/program-status), which Claude Code, Codex and other programs use to report `idle / working / blocked / done / error`.

- At launch a Lua script (`rex do -`) reads the status records of every session, tab and terminal in one go.
- After that, `rex events --all --json` streams `program_status_changed / removed` and other events.
- Screen previews: another Lua script calls each terminal's `format` method for HTML (what `rex capture --format=html` does) and keeps only the last lines. Answers go through a Lua script too, which presses the keys only if the terminal still shows the same prompt.
- Every 20 seconds it reads a fresh snapshot to be safe. If the server goes away it reconnects (it never starts the server for you).
- All light animations run on Core Animation; when nothing changes, CPU use is about 0%.

Any program can light a light:

```sh
printf '\e]7501;state=working:app=my-script:msg=%s\e\\' "$(printf 'Syncing' | base64)"
```

If `rex` isn't found, set its path:

```sh
defaults write dev.rexlights.RexLights rexPath /path/to/rex
```

## Code layout

```
Sources/RexLightsCore/   Logic, with tests: event and snapshot parsing, the state model, light colors, terminal
                         screen HTML parsing, prompt detection, the pet pack format and store, built-in pets,
                         the demo script
Sources/RexLights/       The app: rex CLI wrapper, AgentMonitor, light bar and caption (CALayer), pet (CALayer,
                         skins and hot reload), MCP server, hover list, screen previews and overview,
                         Settings (SwiftUI), menu bar
scripts/                 Installing, building, releasing, the MCP smoke test, recording the README's pictures
```

Text is written in pairs in the code (`L("English", "中文")`); `REXLIGHTS_LANG=en|zh` forces a language for tests.

Debugging aids:
- `RexLights --render-preview DIR` renders the detail list, light bar, every pet's moods, Settings, a hover preview card (preview.png) and the overview (overview.png) to PNG files.
- `RexLights --demo` shows made-up agents and screens (`DemoScript.swift`, `DemoScreens.swift`) instead of connecting to Rex; `--demo-hold N` stays at second N of the script, `--demo-preview BLOCK` keeps that light's preview open, `--demo-overview` opens the overview. `scripts/readme-media.sh [bar] [previews] [pets] [icon]` uses it to record this README's pictures on a Retina screen and puts your settings back afterwards; the backdrop it draws can't cover a full-screen app, so look at the pictures before committing them.
- `RexLights --install-update` installs the latest release at launch, as the menu item does (for testing the updater).
- `RexLights check-update` downloads and verifies the latest release without installing it.
- `RexLights screen-dump SESSION BLOCK` prints the screen as the previews read it and the prompt found on it.
- `RexLights answer SESSION BLOCK choose N | reply TEXT` answers through the same checks as the buttons, for testing.

## License

[MIT](LICENSE)
