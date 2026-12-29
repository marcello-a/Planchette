# Planchette — concept & implementation plan

> **Design history.** This is the plan Planchette started from (July 2026). Much of it shipped in
> a different shape — Swift instead of a Zig core, a JSON state file instead of SQLite, tmux-backed
> durable terminals on top of restore. The [README](../README.md) describes what ships today;
> [ARCHITECTURE](ARCHITECTURE.md) describes how it is built.

## Context

**Problem:** Many iTerm windows across different project folders, most of them running a Claude
Code agent. There is no place that shows: who is asking a question right now? Who is done? Which
terminal is free? Sessions wait unnoticed ("idle"), context switches are expensive, and after a
reboot the whole arrangement is gone.

**Solution:** Planchette — a native terminal IDE (macOS + Linux, no Electron) on the Ghostty engine
(libghostty, MIT) that manages terminal arrangements as persistent workspaces and makes the
attention state of every session visible.

**Decided:**
- Name: **Planchette**
- Platforms: **macOS + Linux from day 1** → a shared core, two native UI frontends (like Ghostty itself)
- Persistence: **restore-based** (no daemon in V1)
- Repo: `~/development/planchette`

## The name

The **planchette** is the pointer on a Ouija board: in a séance with many spirits, it moves to the
spirit that has something to say. That is exactly what the app does — many Ghostty sessions
("spirits"), and the pointer always leads you to the one that speaks up. README pitch:

> **Planchette** — *points you to the session that speaks.*
> A native terminal IDE for running many AI coding agents at once, built on the Ghostty engine. Planchette keeps your terminal layouts persistent across restarts and reboots, and always shows you which session needs your attention — who's asking, who's done, who's free.

Name check done: practically free on GitHub (the biggest repo has 7★, another domain), free on
Homebrew, on npm only a dead mini package (irrelevant for a native app; `@planchette/cli` if needed).

## Core concepts

| Term | Meaning |
|---|---|
| **Session** | One terminal (one libghostty surface + PTY), belongs to a project |
| **Project** | A folder; has priority **high** (favorite / main project) or **normal** (side project) |
| **Group** | A tab group with color + title; holds sessions, shown as tabs or as a cluster (splits) |
| **Attention state** | The state of each session: `working` / `asking` / `done` / `free` |
| **Workspace** | The whole state (all groups, layouts, styles) — persisted continuously |

### State model (the heart of it)

```
            Claude starts a turn              Claude asks / needs a permission
  free ──────────────────────▶ working ──────────────────────▶ asking
   ▲                              │  ▲                            │
   │      Shell idle at prompt    │  │   User answers             │
   │      (OSC 133, no fore-      │  └────────────────────────────┘
   │       ground process, no     │
   │       claude)                ▼  Stop hook (turn ended)
   └────────────────────────── done
```

**Signal sources (no output parsing, no LLM calls):**
1. **Claude Code hooks** (`Notification` = asks / waits for a permission, `Stop` = turn done,
   `SessionStart` = record the session ID). The payload carries `session_id`, `transcript_path`,
   `cwd`. A hook that Planchette installs sends the event to a Unix socket.
2. **Session mapping:** Planchette sets `PLANCHETTE_SESSION=<uuid>` in every terminal — hooks
   inherit the environment, so the event lands at the right terminal without doubt.
3. **Shell integration (OSC 133):** Ghostty's prompt marks. "At the prompt + no foreground
   process" = **free**. Also covers cases without Claude (a build finished, after `push + pr`).
4. **Transcript reader:** reads `~/.claude/projects/**/<session>.jsonl` (tail) for "what is the
   agent working on" (agent board, hover preview) — everything is local, no API call.

## Feature set

### V1
- **Multi-terminal** on libghostty (GPU rendering, native performance)
- **Views:** tabs, tab groups, cluster view (several terminals of a group as splits in one view)
- **Styling:** color + title per session and group; **auto title** (ticket number from the git
  branch, e.g. `ABC-4213`, else the folder name; can be overridden by hand)
- **Path display:** last 2 folders in the tab, full path + details on hover
- **Attention system:** the state model above, a **notification inbox** (a clickable queue:
  `asking` before `done`, favorites first, longest wait on top; a click jumps to the session), an
  **idle timer** ("asking for 12 min"), a **menu bar badge** ("2 questions, 1 done")
- **Favorites:** mark a project high/normal → affects sorting, notifications, switcher
- **Quick switcher:** `⌘K` fuzzy search (title/folder/branch), `⌘⇧.` = "next session that waits" —
  order: favorite+asking → favorite+done → normal+asking → normal+done → recency
- **Free signal:** a terminal reports itself `free` (after push+PR, after every finished process at
  the prompt)
- **Persistence (restore-based):** layout, groups, colors, titles, cwd, scrollback and the Claude
  session ID are saved continuously in SQLite. On start (app restart **and** reboot): terminals in
  the right folder, scrollback restored, Claude continued with `claude --resume <id>`, an optional
  **startup command** per session (e.g. `npm run dev`) starts again.

### V2
- **Agent board ("Mission Control"):** an overview of all sessions — project, branch/ticket,
  state, a one-liner "what is the agent working on right now" (from the transcript JSONL)
- **Hover preview:** the last ~5 output lines, or Claude's actual question, on hover over a tab or
  an inbox entry
- **Project templates:** "open project" spawns a predefined layout (Claude + dev server + git
  terminal, color, title)
- **Free pool:** a free terminal offers "start the next task here?" (one click
  `git checkout master && git pull`)
- **Focus mode:** side-project notifications muted/collected, only favorites interrupt
- **Git context in the tab:** branch, dirty indicator, PR/CI status (via `gh`)
- **Sound hooks:** optionally pass events on to existing hooks (e.g. peon-ping) instead of own sounds
- **Cross-session search** in the scrollback of all sessions

## Windows & restore

- **Start dialog:** when the app starts with a saved session, a dialog asks "Restore" vs. "Start
  fresh". Start fresh archives the old state (`state-previous.json`) instead of deleting it.
- **Multi-window:** every window owns a set of groups and its own selection (`WindowModel` in the
  state). ⌘⇧N opens an empty window; "Move to new window" (group context menu) pulls a group out.
- **Merge:** a secondary window can push its groups back into the main window with the toolbar
  button "Merge into main window"; the empty window closes.
- **Persistence:** the window split survives restart/reboot — on restore every window opens again
  with its groups. The main window has a stable ID; empty secondary windows need not survive a
  restart.

## Tags

Terminals can carry free **tags** (`to test`, `review`, `blocked`, …) — orthogonal to groups: a
group says *where* a session belongs, a tag says *what should happen to it*.

- **Model:** `tags: [String]` per session, persisted; a suggestion list with defaults (`to test`,
  `review`, `blocked`, `wip`), extended by every tag already in use.
- **UI:** a "Tags" context menu on a session (sidebar + tab); tags show as small chips in the
  sidebar, the tab and the quick switcher.
- **End:** "Mark as done" (on a terminal or its project) and a `/clear` take the tags off: they
  were about the work that is over. Snoozing, parking a project and quitting the agent keep them.
- **Search:** the quick switcher matches tags — `test` finds everything tagged "to test".
- **Workflow anchor:** "to test" is the handover point human↔agent: the agent is done → tag the
  session → later work through all `to test` sessions one by one.

## AI assistance (can be switched off)

The app uses data that is already local (Claude transcripts) plus, optionally, the Claude CLI to
**summarize, understand and order** context. Switched off globally by a toggle in the UI
(persisted); default: off.

**Level 1 — deterministic, always available (no LLM call):**
The transcript reader parses the session JSONL (`transcript_path` from the hook events) and
extracts the last user prompt + Claude's last answer. Claude usually ends turns with a summary, so
the last assistant lines are already a usable short description. Shown in the sidebar tooltip and
the inbox.

**Level 2 — LLM condensing (only with the toggle on):**
After every `Stop`/`Notification` event (throttled, at most once a minute per session) a
`claude -p` call (Haiku, headless, uses the existing Claude login — no API key management)
condenses the transcript tail into a **one-line summary** ("builds a feature flag for ABC-4213,
waits for a permission") and a **topic label** (one word). The result is JSON, stored on the
session.

**Level 3 — order & group (only with the toggle on, never automatic):**
From the topic labels the app suggests a grouping ("Group by topic" in the AI menu): sessions with
the same topic move into one group. Suggestions apply only after an explicit click — the AI never
rearranges anything unasked.

**Security/cost frame:** only transcript tails (~30 lines) go to `claude -p`; everything stays on
the machine or in the existing Claude account. Headless calls do not inherit `PLANCHETTE_SESSION`
→ our own hooks stay silent for them.

## Architecture

A monorepo, structured like Ghostty itself (Zig core + Swift macOS app + GTK Linux app):

```
planchette/
├── vendor/ghostty/          # submodule, pinned to a commit → builds libghostty/GhosttyKit
├── core/                    # Zig: libplanchette (C ABI for both UIs)
│   ├── session/             #   session/project/group model, attention state machine
│   ├── pty/                 #   PTY spawn/management, env injection (PLANCHETTE_SESSION)
│   ├── store/               #   SQLite persistence (state + scrollback dumps)
│   ├── ipc/                 #   Unix socket server for hook events (JSON)
│   ├── claude/              #   hook event handling, transcript reader (JSONL tail)
│   └── title/               #   auto-title heuristics (branch ticket regex, path shortening)
├── hook/                    # planchette-hook: a tiny static binary (stdin JSON → socket)
│                            # + an installer that adds the hooks to ~/.claude/settings.json
├── macos/                   # Swift/SwiftUI app, embeds GhosttyKit + libplanchette
├── linux/                   # Zig + GTK4 app (like Ghostty's GTK frontend)
└── docs/CONCEPT.md          # this concept, versioned in the repo
```

**Why Zig for the core:** the same toolchain as Ghostty (it must be there anyway to build
libghostty), lossless interop with the libghostty headers, a trivial C ABI for Swift and GTK,
cross-compilation built in. The Zig std / C interop covers SQLite, Unix sockets and JSON.

**Event flow:**
`Claude hook (Notification/Stop/SessionStart)` → `planchette-hook` (reads stdin JSON +
`$PLANCHETTE_SESSION`) → Unix socket → `core/ipc` → state machine → UI update (inbox, badge, tab
indicator).

**Realistic risk status of libghostty (research 07/2026):** only libghostty-vt (the VT parser) has
a stable tag so far; the full embedding API (rendering, surface widgets) is proven in practice but
not API-stable. The proven way: build libghostty from the Ghostty source and embed it like
Ghostty's own apps do (several third-party projects do this). Consequence: **pin the submodule**,
plan for API drift on updates, spikes first.

## Data model (SQLite)

```sql
projects(id, path, name, priority /* high|normal */, color)
groups(id, title, color, view_mode /* tabs|cluster */, sort_order)
sessions(id, project_id, group_id, custom_title, color, cwd,
         claude_session_id, startup_cmd, layout_slot,
         state /* working|asking|done|free */, state_since,
         scrollback_path, created_at, last_active_at)
events(id, session_id, kind, payload_json, created_at)   -- audit/debug + inbox history
```

Scrollback dumps as files next to the DB (`~/.local/share/planchette/scrollback/<session>.bin`),
written periodically and on detach.

## Order of work

### Phase 0 — spikes (first, each with a hard exit criterion)
- **Spike A (macOS):** build GhosttyKit from `vendor/ghostty`, render **2 surfaces side by side** in
  a minimal SwiftUI app — input, resize and scrollback work. *Exit: 2 interactive terminals in an
  app of our own.*
- **Spike B (Linux):** the same with Zig+GTK4 against libghostty. *Exit: 1 interactive terminal
  widget.* If blocked (an API gap): Linux waits for a libghostty tag, macOS goes first — decided
  after the spike, not before.
- **Spike C (integration):** hook round trip — `settings.json` hook → `planchette-hook` → socket →
  toast in the app, with the right session mapping through the env var. *Exit: Claude asks in
  terminal 2 → the app shows "terminal 2 asks".*

### Phase 1 — terminal skeleton
Multi-session, tabs + groups + cluster view, styling (color/title), auto title, path display
(2 folders + hover), PTY spawn with env injection.

### Phase 2 — attention system
State machine in the core, hook installer, OSC 133 evaluation, notification inbox, idle timer,
menu bar badge, tab state indicators.

### Phase 3 — navigation & priority
Favorites (high/normal), quick switcher ⌘K/⌘⇧. with priority order, free signal.

### Phase 4 — persistence
SQLite store, continuous state snapshots, scrollback dump/restore, `claude --resume` restore,
startup commands. *Acceptance test: kill the app or reboot the machine → everything is back.*

### Phase 5 — V2 features
Agent board, hover preview, templates, free pool, focus mode, git context, sound hooks,
cross-session search.

## Verification (end to end)

1. **Spike criteria** as above — hard, before building on.
2. **Attention flow:** open 3 projects (1 favorite), let Claude work in two → the favorite asks a
   question → the inbox shows it on top, ⌘⇧. jumps there, the badge is right.
3. **Free flow:** run a `commit push pr` workflow in a session → the terminal reports `free` after
   it is back at the prompt.
4. **Persistence:** kill the app hard → restart: layout, colors, titles, scrollback, the running
   Claude conversation (via resume) identical. Then the same test across a reboot.
5. **Mapping:** 2 Claude sessions in the same folder → the events still land at the right
   terminal thanks to the env var.

## Risks

- **libghostty API drift** (the biggest risk): pin the submodule, update deliberately and rarely;
  spikes A/B prove feasibility before any feature work.
- **Linux from day 1** is the least-trodden path — so spike B decides early and honestly whether
  Linux ships in V1 or follows shortly after.
- **Scrollback restore is visual:** restored history is a display, not a living process (processes
  cannot survive a reboot) — startup commands close the gap for dev servers.
- **Hook installation:** `~/.claude/settings.json` is merged, not overwritten; existing hooks
  (e.g. peon-ping) stay untouched.

## First concrete step after approval

Create `~/development/planchette`, `git init`, pin the Ghostty submodule, check this concept in as
`docs/CONCEPT.md`, then start spike A.
