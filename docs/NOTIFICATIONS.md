# Notifications 2.0 — concept

> **Design history.** The plan behind the notifications panel, the menu bar status and the
> done/free split (written at v0.2.6). The [README](../README.md) describes what ships today.

**Goal:** one look is enough to answer three questions:

1. **Who is working — and on what?**
2. **Who needs my input — and which?**
3. **Who is free?**

Today the app reliably answers *"what state is every session in"* (colors, panel, badges). What is
missing is the **"on what"** and **seeing at once without searching** — even when the window is
not in front.

## Current state (v0.2.6+)

| Building block | Status |
|---|---|
| State model ready/running/waiting/error, driven by hooks | ✅ |
| Notifications panel mirrors projects & tabs, a click jumps | ✅ |
| Badges (sidebar + panel) from one color source (`AttentionState.tint`) | ✅ |
| Waiting time ("for 12 min"), "Only active" filter | ✅ |
| Desktop notifications (favorites only), peon-ping sounds, a click focuses | ✅ |
| ⌘⇧K "next waiting session", quick switcher, tags | ✅ |
| **What is a running session working on?** | ❌ only with AI assist (delayed) |
| **What exactly does a waiting session ask?** | ⚠️ `lastMessage`, cut to 2 lines |
| **Visible without the app window (menu bar/Dock)** | ❌ (was planned in the V1 concept) |
| **free vs. done** (terminal empty vs. a result is ready) | ❌ both are "ready" |

## Guiding idea

> **Every row in the panel is a sentence:** `<who> <does what> <since when>` —
> and the most urgent information is never more than a look away:
> menu bar → panel triage → row → hover for the detail → click to act.

Everything stays **deterministic and local** (hooks + OSC, no output parsing, no extra LLM call).
AI assist optionally refines, but is never a precondition.

## Building blocks

### 1. "On what?" — a task line from the prompt (the biggest lever)

The `UserPromptSubmit` hook delivers **the prompt text itself** — today we throw it away. Instead:
store it as `currentTask` on the session (first line, ~100 characters, persisted).

- **running:** `⚙ "fix restore for multiple tabs" — for 3 min`
- **waiting:** the question *plus* the task: you know at once *what the question is about*
- **done:** "done: 'fix restore …'" — what is ready for acceptance?

No LLM, no latency, exactly what I told the agent. AI assist (level 2) may later replace the line
with its summary — `currentTask` is the immediate, always available fallback.

### 2. A triage head in the notifications panel

The project mirror (since v0.2.6) answers "where is what" — but "what needs me NOW" should not have
to be collected. A compact **triage block** goes at the top of the panel, visible only when it is
not empty:

```
┌─ Notifications ───────────── □ Only active ─┐
│ ▌NEEDS YOU (2)                              │
│ ▌🔴 ABC-4802 · Tests failed: 3 of 57 · 1h10 │
│ ▌🔵 ABC-4711 · Permission: npm run build? 12m│
│─────────────────────────────────────────────│
│ ● api-server ★                          [1] │
│   🔵 ABC-4711  "update prompts for …"       │
│      Permission to run `npm run build`?     │
│   🟣 refactor  "migrate to batch api"   3m  │
│   🟢 free                                   │
│ ● web-app                               [1] │
│   …                                         │
└─────────────────────────────────────────────┘
```

Sorting in the triage block: error before waiting, favorites first, longest wait on top (= the
existing `attentionQueue`). A click jumps, as everywhere. The mirror below stays unchanged in tab
order.

### 3. Menu bar status (see without seeing the app)

An `NSStatusItem`, always there (already planned as the "menu bar badge" in the V1 concept):

- **Icon + counters**, colored from `AttentionState.tint`:
  calm `🞅` · active `🟣3` · wants something `🔵2` · error `🔴1`
- **Dropdown = mini triage:** the "Needs you" list; a click activates the app and jumps to the
  session (uses `focusSession`, which exists already).
- The Dock badge shows the same number (`NSApp.dockTile.badgeLabel`).

### 4. Hover = the whole question

`lastMessage` is cut to 2 lines. On hover over a panel row: a popover with the **full question /
error message** + `currentTask` + path — the decision "answer quickly or look at the context
first?" is made without a click.

### 5. "free" vs. "done" (ready gets more precise)

"Green" means two things today. The answer to question 3 ("who is free?") needs the distinction:

| State | Meaning | Signal | Look |
|---|---|---|---|
| **done** | Turn ended, a result waits for acceptance | `Stop` hook | 🟢 filled, "done: <task>" |
| **free** | Prompt empty, nothing to review | `SessionEnd`, `SessionStart` of a fresh conversation (`startup`/`clear`/`resume`) / OSC 133 without an active Claude | ⚪ hollow/grey, "free" |

`/clear` sends `SessionEnd(clear)` **and** `SessionStart(clear)` — both lead to "free", so a lost
event cannot leave the state hanging. Only `SessionStart(compact)` and `SessionStart(fork)` change
nothing: they happen in the middle of a turn, and `running`/`waiting` must survive them.

`done → free` on the next `UserPromptSubmit`, or by hand ("mark as free", exists). No new
persistence break: `AttentionState` gets one more case, with a decoder fallback as for the v0.1
migration path.

### 6. Gentle escalation instead of constant fire

Waiting should stand out without being annoying:

- waiting/error **> 10 min** (configurable): the panel badge pulses once, the menu bar counter
  turns bold; every terminal that is not snoozed or parked gets exactly **one** reminder
  notification ("waiting for 15 min").
- Favorites come first in the panel and the quick switcher. They no longer decide who gets a
  banner: up to 0.2.58 only favorites did, telemetry found no install with a favorite set, and so
  no question and no reminder reached a user who looked elsewhere.

## Non-goals

- **No output parsing** of the terminal (stays a principle).
- **No extra LLM calls** for the core function; AI assist stays an optional refinement.
- **Never answer automatically** (no auto-approval of permissions).

## Phases

| Phase | Content | Effort |
|---|---|---|
| **1 — See at once** | `currentTask` from `UserPromptSubmit` + display in the panel/tab tooltip; triage block in the panel; hover popover | ~1 day |
| **2 — See without a window** | Menu bar status + dropdown triage; Dock badge | ~1 day |
| **3 — More precise & calmer** | done/free split; escalation; panel polish (e.g. a collapsible "free" section) | ~1–2 days |

Each phase can ship on its own; phase 1 solves the biggest pain ("what is it working on right
now?") without a UI rebuild.

## Open questions

1. Triage block: fixed on top (proposal) or a switch "structure ↔ triage"?
2. done/free: are two greens / filled-hollow enough — or a color of its own for done?
3. Escalation threshold: 10 min globally or per project (favorite = shorter)?
4. Menu bar: only counters, or also a mini title of the most urgent session
   ("ABC-4802 ⏳15m")?
