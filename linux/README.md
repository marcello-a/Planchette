# Planchette for Linux (preview)

The Linux frontend of Planchette: a GTK 4 window with VTE terminals around the
**same** logic as the macOS app. Projects, tabs and splits, the attention states
from Claude Code's hooks, the screen fallback, durable (tmux) terminals, restore,
the control API and the `planchette` CLI behave as they do on macOS, because they
are the same code.

## Install

Download `planchette-<version>-linux-<arch>.tar.gz` (x86_64 or aarch64) from the
[releases](https://github.com/marcello-a/Planchette/releases) — check it against its
`.sha256` (`sha256sum -c`) — unpack it, run `./install.sh`
(installs to `~/.local`; `sudo ./install.sh` installs to `/usr/local` for everyone). Then start
**Planchette** from the app menu, or `planchette-app [folder…]` from a shell — each
folder opens as a project.

Needs GTK 4, VTE for GTK 4 and libcurl:

| Distribution | Packages |
|---|---|
| Debian / Ubuntu (24.04+) | `libgtk-4-1 libvte-2.91-gtk4-0 libcurl4` |
| Fedora | `gtk4 vte291-gtk4 libcurl` |
| Arch | `gtk4 vte4 curl` |

Optional: `tmux` (durable terminals), `libnotify` (`notify-send`, desktop
notifications), `secret-tool` (libsecret, the Jira token), `gh` and `git`
(branches and pull requests), `claude` (the agents, and AI summaries).

At its first start the app installs the hook forwarder and the CLI into
`~/.planchette` and merges its hooks into `~/.claude/settings.json`, as on macOS.

## Keys

The macOS menu keys with **Ctrl+Shift** in place of ⌘ — Ctrl alone belongs to the shell.

| Key | Does |
|---|---|
| Ctrl+Shift+T | new terminal in the project |
| Ctrl+Shift+N | new project (folder picker) |
| Ctrl+Shift+W | close the terminal (asks while an agent works) |
| Ctrl+Shift+D / E | split right / down |
| Ctrl+Shift+K | quick switcher |
| Ctrl+Shift+F | find in the terminal |
| Ctrl+Shift+C / V | copy / paste |
| Ctrl+Shift+I | notifications panel |
| Ctrl+, | settings |
| Ctrl+Shift+Q | quit |
| Ctrl+Tab, Ctrl+Shift+Tab | next tab, next project |

The shortcuts work on any layout: on a Cyrillic, Greek or Hebrew layout they are the keys
where the Latin letters are (`ShortcutKeys`).
| Alt+1…9 | tab 1…9 |
| Ctrl+click on `path:line` | open the file at that line in the project's IDE |

## What is there, and what is not yet

| On Linux now | Not yet on Linux |
|---|---|
| Projects, terminals, tabs, split panes | The notepad |
| Attention states from hooks (Claude Code, Codex, Gemini CLI, Qwen Code, Copilot CLI, Cursor CLI, Grok, Mistral Vibe, Kimi Code, Droid, Auggie, Cline) and the screen rules | Jira panel, to-do board, Reviews panel (their polls are shared, their views are not) |
| Notifications panel, desktop notifications, the count in the window title | Project folders, colors and tags as editable UI; drag and drop |
| Quick switcher (the shared `SearchRanking`) | Settings beyond language, appearance, restore and durable terminals; custom shortcuts; the Help tab |
| Find in a terminal | Onboarding and feature hints |
| Durable terminals (tmux), restore with scrollback and `claude --resume` | Auto-update (no updater: install the next tarball) |
| Control API and the `planchette` CLI, the native hook forwarder | Telemetry (off: it only runs from a packaged macOS app) |
| Dev-server links (`/proc/net/tcp`), branches and PRs, AI summaries, sleeping idle Claudes | Import from iTerm2 / Terminal.app (AppleScript) |
| IDEs: VS Code, Cursor, Windsurf, Zed, JetBrains, Sublime (by their launchers) | A finished shell command (OSC 133) — see below |

**Flatpak.** See the [draft manifest and sandbox limitations](packaging/flatpak/README.md)
for an experimental build from the Linux release tarball.

**A finished shell command.** On macOS libghostty reports OSC 133 `D;<status>`, which
ends `running`/`waiting` when the foreground program exits without a hook (a killed
agent). VTE 0.76 (Ubuntu 24.04) does not expose it; VTE 0.78 does (`termprops`). Until
then the hooks and the screen rules carry the states alone, and a killed agent stays
`running` until you mark it done.

**Why VTE, not libghostty.** libghostty's embedded runtime does not render on Linux
(`vendor/ghostty/src/renderer/OpenGL.zig`: "libghostty is strictly broken for rendering
on this platforms"). VTE is the GTK terminal widget of GNOME Terminal and Ptyxis. When
libghostty renders under GTK, `TerminalView` is the one file to swap.

## How the port is built

```
linux/
├── Package.swift            GTK 4 + VTE through a system-library module (CGtk)
├── shared-sources.txt       the macOS sources the Linux app compiles unchanged
├── shared-tests.txt         the macOS tests that run on Linux
├── Sources/PlanchetteLinux/
│   ├── Shared/              symlinks into macos/Planchette/Sources/Planchette
│   ├── Platform/            Linux stand-ins: AppKit/Combine/os shims, /proc, IDEs,
│   │                        notify-send, secret-tool, LinuxBundle (install layout)
│   └── App/                 the GTK app: windows, sidebar, tabs, splits, dialogs,
│                            TerminalView (VTE) and TerminalRegistry
└── scripts/                 build in Docker, tests, packaging, install
```

- **One source of truth.** `AppState`, the models, the hook server, the control API, the
  screen rules, durable terminals and every pure helper are the macOS files, linked in
  (`scripts/link-shared.sh`). Platform differences are `#if os(Linux)` branches inside
  them (libproc → `/proc`, kqueue → `poll`, `getpeereid` → `SO_PEERCRED`) or Linux types
  with the macOS names (`NSApp`, `NSAlert`, `NSWindow`, `ObservableObject`,
  `@Published`, `TerminalRegistry`, `NotificationService`, `Keychain`, `IDEs`).
- **The run loop.** GTK runs the main loop; Foundation's main thread work runs inside it
  only when there is any (`FoundationPump`): a GLib source on libdispatch's main-queue
  event fd (the main queue, the main actor) and one timeout set to the next due `Timer`.
  An idle app wakes about 5 times a second (`scripts/idle.sh`; it was 108 with a fixed
  8 ms tick). Main-queue code must never spin a nested loop — alerts from async code are
  shown without blocking (`ModalAlert`).
- **Redraw.** Every `@Published` write calls `objectWillChange`; the window redraws once
  per main-loop pass, and each part (sidebar, tab bar, split tree, notifications) only
  when what it shows changed.

## Develop

From a Mac (Docker or OrbStack) or on Linux:

```sh
docker build -t planchette-linux-dev linux       # once: Swift 6.2 + GTK 4 + VTE + Xvfb
linux/scripts/build.sh                           # swift build
linux/scripts/build.sh swift test                # the shared unit tests (458)
linux/scripts/build.sh bash scripts/e2e.sh       # the app under Xvfb: API, hooks, states
linux/scripts/build.sh bash scripts/ui.sh        # real key presses: splits, switcher, find, dialogs, layouts
linux/scripts/build.sh bash scripts/idle.sh      # main-thread wake-ups of the idle app
linux/scripts/build.sh bash scripts/package.sh   # → linux/dist/*.tar.gz
docker run --rm -v "$PWD/linux:/w" ubuntu:24.04 bash /w/scripts/test-install.sh
```

Screenshots of the runs land in `linux/.out/`.

A change to a shared file must build on both platforms: `swift build` in
`macos/Planchette` and `linux/scripts/build.sh`. A new shared file goes into
`shared-sources.txt`; a macOS-only call in a shared file gets an `#if os(Linux)` branch
or a stand-in in `Platform/`.
