<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="Planchette">
</p>

<h1 align="center">Planchette</h1>

<p align="center">
  <b>Run many AI coding agents at once and always know which one needs you.</b><br>
  <a href="https://marcello-a.github.io/Planchette/">marcello-a.github.io/Planchette</a>
</p>

<p align="center">
  <a href="https://github.com/marcello-a/Planchette/releases/latest"><img src="https://img.shields.io/github/v/release/marcello-a/Planchette?label=release" alt="Latest release"></a>
  <a href="https://github.com/marcello-a/Planchette/actions/workflows/release.yml"><img src="https://github.com/marcello-a/Planchette/actions/workflows/release.yml/badge.svg" alt="Build &amp; Release"></a>
  <a href="https://github.com/marcello-a/Planchette/releases"><img src="https://img.shields.io/github/downloads/marcello-a/Planchette/total" alt="Downloads"></a>
  <img src="https://img.shields.io/badge/platform-macOS%20%7C%20Linux%20preview-555" alt="Platform: macOS, Linux preview">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/marcello-a/Planchette" alt="MIT license"></a>
  <a href="https://ko-fi.com/boneslab"><img src="https://img.shields.io/badge/Ko--fi-Support-ff5e5b?logo=ko-fi&logoColor=white" alt="Support on Ko-fi"></a>
</p>

<p align="center">
  A native macOS terminal built on <a href="https://ghostty.org">Ghostty</a> (libghostty), with a <a href="linux/README.md">Linux preview</a>.<br>
  Terminals are grouped into projects, projects into folders, and every terminal carries a state:
  <b>running · waiting · error · done · free</b>.
</p>

<p align="center">
  <img src="docs/images/hero.gif" width="900" alt="Six projects in one window. ios-app finishes and turns green, web-app asks for permission and turns blue, ⌘⇧. jumps to it, the answer sends it back to work, ⌘⇧, goes on to the next active terminal and ⌘⇧- back">
</p>

> **Three things set Planchette apart:** [everything stays](#everything-stays) — quit, update or
> crash, and the next launch puts every session back — [the notepad](#the-notepad) — prompts
> written ahead, sent with one click — and [reviews](#reviews) — the pull requests that wait for
> you, reviewed by Claude where nobody works, sent only after you decided.

## Install

### macOS

macOS 14+ on Apple Silicon.

```sh
curl -fsSL https://raw.githubusercontent.com/marcello-a/Planchette/main/scripts/install.sh | sh
```

Verifies the download against the release's `SHA256SUMS`, installs to
`/Applications`, clears the quarantine flag. ~120 lines, read it first if you like:
[`scripts/install.sh`](scripts/install.sh).

```sh
sh install.sh 0.2.58                          # pin a version
PLANCHETTE_DEST=~/Applications sh install.sh  # install elsewhere
```

Or with [Homebrew](https://github.com/marcello-a/homebrew-tap):

```sh
brew trust --cask marcello-a/tap/planchette   # Homebrew loads third-party casks only when trusted
brew install --cask marcello-a/tap/planchette
```

Or grab `Planchette.dmg` from the [latest release](https://github.com/marcello-a/Planchette/releases/latest).
Updates come in-app afterwards (**Install & Relaunch**, or staged until you quit).

<details>
<summary><b>"Apple could not verify Planchette is free of malware"</b></summary>

Expected — the app is ad-hoc signed, not notarized (that needs a paid Developer
ID). The install script above clears the flag for you. By hand:

```sh
xattr -dr com.apple.quarantine /Applications/Planchette.app
```

Or *System Settings → Privacy & Security → Open Anyway* after the first blocked
launch. On macOS 14, right-click the app → *Open*.
</details>

### Linux (preview)

x86_64 or aarch64, with GTK 4, VTE for GTK 4 and libcurl (Ubuntu 24.04+:
`libgtk-4-1 libvte-2.91-gtk4-0 libcurl4`). Each release carries a tarball per
architecture with its `.sha256`:

```sh
v=0.2.58 a=$(uname -m)
u=https://github.com/marcello-a/Planchette/releases/download/v$v/planchette-$v-linux-$a.tar.gz
curl -fsSLO $u -O $u.sha256 && sha256sum -c planchette-$v-linux-$a.tar.gz.sha256
tar -xzf planchette-$v-linux-$a.tar.gz && planchette-$v-linux-$a/install.sh
```

`install.sh` installs to `~/.local` (`sudo` installs to `/usr/local`). Start **Planchette**
from the app menu, or `planchette-app [folder…]`. A GTK window with VTE terminals around the
same logic as the Mac app; no notepad, Jira, to-do or Reviews panels and no auto-update yet.
Packages for other distributions, the keys and what is missing: [`linux/README.md`](linux/README.md).

## Everything stays

**This is the feature the rest is built around: whatever happens to the app or the Mac, the next
launch puts your work back.** Every project and folder; every terminal in its working directory,
with what it had printed and the line you were halfway through typing; every Claude conversation,
resumed where it stopped; your tags, colors, notes, window layout and settings. It comes back by itself, with no question
(Settings → Terminals can bring back the *Restore* or *Start fresh* dialog), and a fresh start archives
the old workspace (`state-previous.json`) instead of deleting it. Saved arrangements are never touched.

| | Quit, update (*Install & Relaunch*), crash | Reboot or logout |
|---|---|---|
| Projects, folders, tabs and their splits, windows, tags, colors, notes, settings | kept | kept |
| What each terminal printed, and the line you were typing at its prompt | kept | kept |
| A Claude conversation | resumed with `claude --resume` — in a durable terminal it never stopped | resumed with `claude --resume` |
| Another agent's conversation (Codex, Gemini, Qwen, Copilot, Cursor, Grok, Kimi, Droid, Auggie, Cline) | resumed with its own command (`gemini --resume <id>`, …) — in a durable terminal it never stopped | resumed with its own command |
| A dev server or other startup command | started again — in a durable terminal it never stopped | started again |

No terminal app can keep a process alive through a reboot. What *can* survive an update or a crash
is a running agent, and that is what [durable terminals](#setup--what-unlocks-what) are for: with
tmux installed the agent keeps working while Planchette is gone, and reopening re-attaches to the
**live** session instead of resuming a conversation. Planchette offers them on the first launch,
and once after each update until you have them.

<p align="center">
  <img src="docs/images/restore.gif" width="900" alt="An e2e run counts its specs in a durable terminal. ⌘Q closes Planchette; at the next launch the run is further on and everything is back">
</p>

## The notepad

**Prompts, ready to send.** Every terminal has a notepad at the right of its tab (⌘J), saved with the
workspace. Write the next prompts while the agent works; send each one with a click.

<p align="center">
  <img src="docs/images/notepad.gif" width="900" alt="⌘J opens the notepad beside the terminal with two prompts; a third is typed while the agent works; when it is done, ⌘↩ sends the first one">
</p>

- **Two buttons per prompt.** The down arrow adds it to the terminal as a draft, the return arrow
  adds it and presses Return. ⌘↩ in a prompt does the same as the return arrow.
- **Markdown as you type** — headlines, lists, quotes, code, bold, italic — sized to the width of the
  pad. The text stays as typed, so what reaches the terminal is what you wrote.
- **A prompt is a block** that ends at a blank line (one to three Returns, a setting), and a code
  fence is one prompt. A prompt that was sent leaves the pad, or is struck through (Settings → Terminals).
- **Lists go on by themselves.** Return after `1. step` writes `2. `, and the items below count on;
  Return on an empty item ends the list. Bullets, `- [ ]` tasks (a click on the box ticks it) and
  `> ` quotes work the same; Tab and ⇧Tab move an item in and out.
- **Code looks like code.** A fenced block is set in small monospaced type with colours and a box,
  and folds after two lines — click "more lines" to open it, or put the insertion point in it.
  ```` ``` ```` and Return writes the closing fence. Lines that look like code, pasted or typed, get a
  bar that puts them in a block with the language named.
- **Markdown keys.** ⌘B, ⌘I and ⌘E put `**bold**`, `*italic*` and `` `code` `` around the
  selection (again takes them off); a backtick typed over a selection does the same. A web address
  pasted over selected words makes `[words](address)`, and ⌘-click opens it. In a code block, the
  context menu formats only that block with AI.
- **The ⋯ menu** formats the whole pad with AI (Claude Haiku: the same words as clean Markdown;
  ⌘Z undoes it), shows the **history** — the last 100 prompts sent and lines deleted, to put back or
  copy — and closes the pad.

## Reviews

**The pull requests that ask for your review, beside the bell.** The icon left of the
notifications bell switches the right panel to them (needs `gh`). Claude reviews each one in a
checkout nobody works in; you decide per finding; nothing reaches GitHub before you click send.

> **Alpha, off by default.** Switch it on in Settings → General → Alpha → Reviews. While it is
> off there is no icon, and Planchette asks GitHub for no review requests.

<p align="center">
  <img src="hints/reviews.gif" width="420" alt="The Reviews panel: a PR asks for a review, a free checkout is picked, Claude reviews it in its own terminal, the findings come back with Comment, Fix or Skip preselected, Set all changes them at once, and Send review posts it">
</p>

- **A checkout nobody works in.** A request opens in place with the checkouts of its repo. A busy
  one — an agent running or open on a work branch, an unread result, uncommitted changes, a dev
  server — is named with its reason and never offered; the free one untouched longest is
  suggested; a temporary worktree is always there and goes once the review is sent. The start
  button names the model and the effort ("Start review · Opus · High"); the menu beside it
  changes them.
- **One decision per finding.** Comment (with a suggestion where there is one), Fix (a commit on
  the author's branch) or Skip — preselected from the severity; "Set all" changes them at once,
  and the verdict follows.
- **Calm.** A blue dot and one banner for a request to you; team-only requests stay out unless you
  want them; new commits or a new request after your review bring the row back as *Updated*.
- **Your list.** A menu at the top shows one repository only. The × on a row takes it off the
  list until the author asks again. A request counts its age from when GitHub asked, not from
  when Planchette first saw it.
- **Your skill or ours.** The review runs as the Claude Code skill `review-pr`. Without one of
  your own, Planchette adds [its default](skills/review-pr/SKILL.md) to `~/.claude/skills` and keeps
  it current; yours is never touched.

## See it work

<p align="center">
  <img src="docs/images/quick-switch.gif" width="900" alt="⌘K opens the search over every project; typing rate finds the failing rate limiter terminal, and Enter jumps there">
</p>

<p align="center"><sub>Recorded from the app itself. A question arrives in another project; search
(⇧⇧) finds it and Enter jumps there; ⌘F finds text in the terminal, every match highlighted.</sub></p>

## Setup — what unlocks what

Planchette works out of the box. Its best features switch on the moment their
one prerequisite exists — nothing to configure:

| You have | You get |
|---|---|
| **tmux** — `brew install tmux` | **Durable terminals.** Agents survive quit, crash and *Install & Relaunch*: the shell runs in a private tmux server that outlives the app, and reopening re-attaches to the **live** session — the turn keeps running — instead of merely resuming a conversation. On by default as soon as tmux is found. ⌘F searches tmux's history for them. |
| **Claude Code** | **Live states with zero setup.** Planchette installs its hooks into `~/.claude/settings.json` on first launch. Every color in the sidebar — running, waiting, error, done — comes straight from the agent. Tabs take their names from Claude's own name for the conversation. |
| **Codex** | Recognized too: a hook claims the terminal (auto-installed into `~/.codex/hooks.json` when `~/.codex` exists), and screen detection reads the states off its TUI. |
| **Gemini CLI, Qwen Code, Copilot CLI, Grok, Mistral Vibe, Kimi Code, Droid, Auggie, Cline** | **The same live states.** Planchette writes its hooks into each agent's own config when the agent's folder exists (`~/.gemini`, `~/.qwen`, `~/.copilot`, `~/.grok`, `~/.vibe`, `~/.kimi-code`, `~/.factory`, `~/.augment`, `~/.cline`); a question the agent's hooks do not report is read off its screen. Each agent's conversation comes back with its own resume command; Mistral Vibe gets its scrollback back instead. **Cursor CLI** runs Planchette's Claude hooks and is recognized by them. |
| **Any model behind Claude Code** | DeepSeek, Qwen, Kimi and GLM offer Anthropic-compatible endpoints (`ANTHROPIC_BASE_URL`): Claude Code on those models is Claude Code to Planchette, with everything above. |
| **`claude` on your PATH** | **AI summaries** — one line per terminal saying what it is actually doing, via headless `claude -p` on your existing login. On by default; toggle in Settings → General. |
| **`gh`** (GitHub CLI) | **Pull request pills.** The PR of each terminal's branch and its review state, on its row; click it to open the PR. It follows a `git checkout`, a `gh pr create` or a `cd` at once. **[Reviews](#reviews):** the PRs that ask for your review, in the right panel (icon left of the bell). |

Also worth a second:

- **Allow notifications** when macOS asks — clicking a banner jumps straight to
  the terminal that needs you, even relaunching the app if it has to.
- Durable terminals have one trade-off: tmux cannot pass the terminal's keyboard
  protocol through, so a modified Return reaches a program as a plain Return. For
  Claude Code Planchette sends the keys it has instead — ⇧↩ adds a line (⌃J), ⌃↩
  sends now (⌃X ⌃S) — so only other programs lose ⇧↩. To do without durable
  terminals, turn them off in *Settings → Terminals*. It applies to terminals
  created from then on; existing ones keep what they were created as. A reboot
  still ends everything — tmux's server dies with the machine.

## What it does

### Know who needs you

- Every terminal shows what it is doing: **running · waiting · error · done · free**. The states
  come from agent hooks, with a screen fallback every 1.5 s (6 s for an idle terminal out of sight) when the hooks stay silent — rules in
  editable JSON.
- A finished or interrupted command ends its state: the "?" of a `brew install` question goes
  when the command does.
- Notifications panel: the terminals with news — a question, an error, a finished turn — by
  project, favorites first; read and unread, menu-bar and dock badges, and ⌘⇧. jumps to the most
  urgent waiting terminal. ⌘⇧, goes to the next active one, ⌘⇧- back to where you were.
- **[Reviews](#reviews)** (alpha, Settings → General; the icon left of the bell, needs `gh`): the
  pull requests that ask for your review, in the same panel.
- Snooze a terminal or a project (1 h / 2 h / tomorrow 9:00) with a reminder when it ends, or park
  a project you are not working on.
- Background agents and shells show under the state icon, and the terminal stays purple (running,
  with a globe in place of the robot) while they work, so a terminal that looks idle but still
  works says so. Optional per terminal:
  context ring, model, prompt-cache timer, and the pull request with its review state.

### Find your way

<p align="center">
  <img src="docs/images/search.png" width="900" alt="The search over the whole workspace: words in any order, the matched letters in bold, and the line where each hit was found">
</p>

- **Search from anywhere with ⇧⇧** (or ⌘K; change the keys in Settings → Shortcuts). Words in any order across
  title, path, project, branch, tags, notes, summary, last message and pull request; `#2093`
  jumps to a ticket or PR number; matched letters are bold and a line says where each hit was found.
- **Move by keyboard.** ⌘1–⌘8 open a tab of the project in front (⌘9 the last), ⌥⌘1–⌥⌘9 a
  project; ⌥⌘← / ⌥⌘→ step through tabs, ⌥⌘↑ / ⌥⌘↓ through projects, ⌃Tab and ⌃⇧Tab cycle them.
  ⌃⌘T reopens the tab you closed last, with its Claude conversation. *Settings → Shortcuts* lists
  every key and changes the menu keys.
- **Find in a terminal with ⌘F.** Every match is highlighted and counted, Enter steps through them.
  For a durable terminal the search runs in tmux, which keeps its history.
- **Tabs are named after what the session is about** — Claude's own name for the conversation,
  else the AI summary, else your last prompt — not after the branch. *Settings → Tabs* changes what
  names a tab and what else it shows (folder, branch, tags). The tab bar scrolls with a swipe or
  the mouse wheel, and the **+** stays in reach.
- **Each project wears its color** — the tab bar, the project panel, the overview — as a gradient
  in the color you pick; a project without a color stays plain. *Settings → General → Project
  color* turns it off, keeps it on the label, or makes it colorful, subtle (the default) or faint.

### Organise work

<p align="center">
  <img src="docs/images/folder.png" width="900" alt="A folder's overview page: every project in it, its state and its terminals; in the project panel the folder's projects light up in its colour, tied to it by thin tree lines">
</p>

- **Projects in folders, everything by drag and drop:** a project into any folder or next to a
  project in another one, a terminal into another project or to another place in its own, a folder
  above or below another. Thin tree lines in the folder's or the project's colour show what belongs
  where — in full for the folder and the project you are in, stepped back for the rest. Click a
  folder for an overview — every project, its state, its terminals — while the panel tints what is
  in it.
- **Main terminals:** right-click a terminal → *Mark as main terminal*. It carries a star and stays
  under its project when you fold it, so the terminal you come back to is always a click away.
- Tabs that split, as in iTerm2: drag a tab onto a terminal's edge to split it, a pane's title back onto the tab bar to make it a tab; ⌘D / ⌘⇧D split off a new terminal; one button puts every tab in one view.
- Tags (with a list you edit), colors, favorites, notes; multi-select (⌘/⇧-click)
  for batch actions.
- **A project with one terminal is one row:** the state, the name and its work branch, then what it
  is doing and since when — no arrow, no second row repeating the name. Its colour is a dot at the
  right end, which turns into the close button on hover. `main` and `master` stay
  out of the way: they say nothing about a checkout.
- **As much detail as you want.** A detail level — *Minimal*, *Standard*, *Everything* — sets the
  project panel in one click, and every detail (path, branch, pull request, prompt, age, tags,
  notes, Claude's model and context) has its own switch, each with a live example, in
  *Settings → Project panel*.

<p align="center">
  <img src="docs/images/detail-levels.png" width="900" alt="The project panel at the three detail levels side by side: Minimal, one line per project; Standard, the work branch after the name and the prompt under it; Everything, main and master too">
</p>

- **A to-do board** (Settings → General → Panels): a queue, then running, waiting and done, in the
  terminal states' colours. Point a card at a project or a terminal and it shows that terminal's
  live state; a card can move to Done by itself when its PR is merged.
- **Your Jira tickets beside the terminal** (Settings → General → Panels): your own JQL queries as
  sections of cards, a terminal for a ticket from its menu, the last tickets kept when offline.
  The API token stays in the Keychain.
- Multiple windows, and merging them back. Saved arrangements rebuild a whole workspace in one click.

<p align="center">
  <img src="docs/images/cluster.png" width="900" alt="Every tab of a project in one view (Combine All Tabs)">
</p>

### Terminals

- Durable terminals (needs tmux, then on by default): agents survive quit, crash and update.
- Git worktrees as projects (⌘⇧T), with cleanup on close.
- **Idle Claude can sleep** (Settings → Terminals, off by default): after 2, 8 or 24 hours with
  nothing for you, Claude in that terminal ends to free its memory (150–500 MB with its MCP
  servers); opening the terminal resumes the conversation.
- Dev servers show as clickable port chips on their project, opening the address the server
  announced (`https://app.example.test:8082`, network URL first) — found by process, so a server
  started in an IDE terminal counts too. Settings → General → Panels switches them off.
- *Look at code* (right-click a tab): jumps to the window an IDE already has the project open in — otherwise opens it
  in the IDE the checkout belongs to (`.idea` → JetBrains, `.vscode` → VS Code), else the one you
  last worked in; *Open in* picks another and *Default IDE* sets one.
- A notepad at the right of every terminal (⌘J), saved with the workspace: a prompt runs to the blank line that ends it, Markdown is shown as you type (lists go on with Return, code blocks fold after two lines and have colours), and two buttons load a prompt into the terminal — as a draft, or with Return pressed. A loaded prompt leaves the pad (or is struck through; Settings → Terminals). Its ⋯ menu formats the pad with AI and keeps a history of the last 100 prompts sent and lines deleted.
- Drop a screenshot onto a Claude terminal → pasted as an image, not a path.
- Import open cwds from iTerm2 / Terminal.app, or drop a folder from Finder.
- Links open with ⌘-click; a link that would run something is shown, not run. A printed path
  (`src/Foo.php:42`, also from a container: `/var/www/html/src/Foo.php`) opens at its line in
  the project's IDE. A program that asks for your clipboard, or a paste that could run commands,
  asks you first.
- A durable terminal that runs a program (`k9s`, a port-forward) shows `>_` and the program's
  name instead of "free" — a database icon for a database client or a tunnel to one.
- 7 UI languages, light, dark or system.

### First launch, updates, settings

<p align="center">
  <img src="docs/images/welcome.png" width="900" alt="The welcome screen: what Planchette keeps for you, the durable terminals with the install command, and where the settings are">
</p>

- **A welcome for a first launch** says what the app is for and sets up durable terminals on the
  spot: the install command to copy, or a terminal with it typed.
- **After an update**, if you do not have durable terminals, one offer — with "don't show this
  again".
- **The update dialog lists every change**, each opening to its full text, with "Expand all".
  *Install & Relaunch* is the default, and the session comes back by itself.
- **Only the latest release is installed.** One that waits for the next quit is replaced when a
  newer one comes out, never installed one after the other.

<p align="center">
  <img src="docs/images/settings.png" width="340" alt="Settings, Tabs: what names a tab, with an example">
  &nbsp;&nbsp;&nbsp;
  <img src="docs/images/update.png" width="340" alt="The update dialog: every change of the release as a list, each opening to its full text">
</p>

### For agents

- Socket API + `planchette` CLI in every terminal: list, open, focus, prompt, wait, read,
  `notification list` and `review list` — the notifications and the Reviews panel as JSON for
  anything else you want to show them in ([manual](docs/API.md)). `session get` also says what an agent still runs in the background.
- So an agent can start a reviewer beside itself and block on its verdict
  ([skill](skills/planchette/SKILL.md)).
- Optional AI assist: one-line summaries per session via headless `claude -p`.

## Privacy

Planchette asks once whether it may send a report under a random ID, at most one a day and only on a day you use it: which features are used, how
big the workspace is, which errors and crashes happened. Nothing is sent before you say yes, and
never a path, a name, a prompt or terminal text. Settings → Privacy changes the answer and shows
the last report word for word. [What exactly is sent](docs/TELEMETRY.md).

## Develop

```sh
# once: build GhosttyKit from the pinned submodule (needs Zig in .tooling/)
cd vendor/ghostty && ../../.tooling/zig/zig build -Demit-macos-app=false \
  -Dxcframework-target=native -Doptimize=ReleaseFast && cd ../..
cp -R vendor/ghostty/macos/GhosttyKit.xcframework macos/Planchette/

cd macos/Planchette
swift test
swift build && GHOSTTY_RESOURCES_DIR=$PWD/../../vendor/ghostty/zig-out/share/ghostty \
  ./.build/debug/Planchette
```

```sh
sh scripts/package.sh          # → dist/Planchette.{app,dmg,zip}
sh scripts/release.sh 0.2.59   # tag, build, publish a GitHub release
```

A merge to `main` releases by itself when its pull request ticks "Trigger new release"
([CONTRIBUTING](CONTRIBUTING.md), "Releasing"); the Linux tarballs follow from CI.

Linux, on Linux or in Docker / OrbStack on a Mac ([linux/README.md](linux/README.md), "Develop"):

```sh
linux/scripts/build.sh swift build   # the GTK app, from the same logic files
linux/scripts/build.sh swift test    # the shared tests on Linux
```

Run a second instance without touching your workspace — `$HOME` does **not**
isolate it, this does:

```sh
PLANCHETTE_STATE_DIR=/tmp/demo /Applications/Planchette.app/Contents/MacOS/Planchette
```

Fire a hook by hand to watch a terminal change state:

```sh
echo '{"hook_event_name":"Notification","message":"needs permission"}' \
  | PLANCHETTE_SESSION=<terminal-uuid> hook/planchette-hook
```

The pictures in `docs/images` come from the running app — a made-up workspace in an isolated
instance, captured window by window. Take them again after a UI change:

```sh
scripts/perf/with_displays.sh 900 python3 scripts/perf/screenshots.py \
  macos/Planchette/.build/debug/Planchette
```

| Where | What |
|---|---|
| `macos/Planchette` | the app (Swift/SwiftUI) |
| `linux/` | the Linux preview (GTK 4 + VTE), built from the macOS logic files listed in `linux/shared-sources.txt` |
| `hook/` | the hook forwarder (`planchette-hook.c`, and the `planchette-hook` script it falls back to), which sends Claude Code hook events to the socket, and the `planchette` CLI |
| `scripts/` | install, package, release; `perf/` measures and photographs the running app |
| `skills/` | the planchette skill for agents, and the default `review-pr` skill the Reviews panel installs |
| `docs/` | concept, architecture, the API manual |

## Docs

[CONCEPT](docs/CONCEPT.md) · [ARCHITECTURE](docs/ARCHITECTURE.md) ·
[API](docs/API.md) · [TELEMETRY](docs/TELEMETRY.md) · [CONTRIBUTING](CONTRIBUTING.md) · [AGENTS](AGENTS.md) ·
[CHANGELOG](CHANGELOG.md) · [LINUX](linux/README.md) · [SECURITY](SECURITY.md) ·
[CODE OF CONDUCT](CODE_OF_CONDUCT.md) · [ROADMAP](ROADMAP.md) · [THIRD-PARTY NOTICES](THIRD_PARTY_NOTICES.md)

Questions and ideas go to [Discussions](https://github.com/marcello-a/Planchette/discussions), bugs to
[Issues](https://github.com/marcello-a/Planchette/issues/new/choose). New here? The
[good first issues](https://github.com/marcello-a/Planchette/labels/good%20first%20issue) are a place to start.

## Status

macOS ships and updates itself. Linux is a preview: x86_64 and aarch64 tarballs come with
every release, without the notepad, the Jira, to-do and Reviews panels or auto-update yet.

## Support

Planchette is free and open source. If it saves you time, you can sponsor me on GitHub or buy me a coffee on Ko-fi:

<a href="https://github.com/sponsors/marcello-a"><img src="https://raw.githubusercontent.com/marcello-a/marcello-a/main/assets/github-sponsor-button.png" height="40" alt="Sponsor on GitHub"></a>
<a href="https://ko-fi.com/boneslab"><img src="https://storage.ko-fi.com/cdn/kofi2.png?v=6" height="40" alt="Buy me a coffee at ko-fi.com"></a>

---

*A planchette is the pointer on a Ouija board: in a séance with many spirits, it
moves to the one that has something to say.*

[MIT](LICENSE). Planchette ships libghostty and other open source software under their own
licenses: [THIRD_PARTY_NOTICES](THIRD_PARTY_NOTICES.md).
