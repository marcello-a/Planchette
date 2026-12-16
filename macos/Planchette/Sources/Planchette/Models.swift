import Foundation
#if canImport(SwiftUI)
import SwiftUI
#endif

/// Attention state of a terminal session — the heart of Planchette.
/// Color system: green = done (result ready for review), purple = running,
/// blue = waiting for your input, red = error, gray = free (nothing to do).
enum AttentionState: String, Codable {
    case ready    // green  — turn/command finished, result awaits your review
    case running  // purple — an agent or command is running
    case waiting  // blue   — waiting for YOUR input (question / permission)
    case error    // red    — the last command or agent exited with an error
    case free     // gray   — empty prompt, nothing to review, take me

    var symbol: String {
        switch self {
        case .ready: "circle.fill"
        case .running: "circle.dotted"
        case .waiting: "questionmark.bubble.fill"
        case .error: "exclamationmark.triangle.fill"
        case .free: "circle"
        }
    }

    var tint: Color {
        switch self {
        case .ready: .green
        case .running: .purple
        case .waiting: .blue
        case .error: .red
        case .free: .gray
        }
    }

    /// Localized name for the settings legend / inbox.
    var label: String {
        switch self {
        case .ready: L10n.t(.stateReady)
        case .running: L10n.t(.stateRunning)
        case .waiting: L10n.t(.stateWaiting)
        case .error: L10n.t(.stateError)
        case .free: L10n.t(.stateFree)
        }
    }

    /// Does this state belong in the attention inbox?
    var needsAttention: Bool { self == .waiting || self == .error }

    /// Sort priority (lower = more urgent) — the notifications panel's order,
    /// and what decides which state stands for a whole project.
    var rank: Int {
        switch self {
        case .error: 0
        case .waiting: 1
        case .running: 2
        case .ready: 3
        case .free: 4
        }
    }

    /// The single state that represents a set of terminals: the most urgent
    /// one, so a project badge can never hide an error behind a calm green.
    /// Empty (a project without terminals) is `free` — there is nothing going on.
    static func mostUrgent(of states: [AttentionState]) -> AttentionState {
        states.min { $0.rank < $1.rank } ?? .free
    }

    /// Is this terminal actively doing / holding something (not idle)?
    var isActive: Bool { self != .ready && self != .free }

    /// What "Only active" keeps in the notifications panel: whatever is waiting or failed, and a
    /// finished turn for as long as its done check is fresh. A result is not idle until the check
    /// clears itself (`DoneExpiry`) and the terminal is free again — until then it is still news,
    /// so a filter for "what wants me" must not hide it.
    ///
    /// A running terminal is left out unless `includeRunning`: it is working, it does not need
    /// you, and a list of what does should not be full of what does not.
    func isCurrent(since: Date, expiry: DoneExpiry, now: Date, includeRunning: Bool = false) -> Bool {
        switch self {
        case .waiting, .error: true
        case .running: includeRunning
        case .ready: !expiry.isExpired(since: since, now: now)
        case .free: false
        }
    }

    /// Whether the notifications panel lists a terminal in this state. A free one never: free is
    /// the absence of news, and a terminal with nothing to report is not a notification — with
    /// two dozen idle terminals the panel was a second sidebar instead of a list of what happened.
    /// "Only active" then narrows the rest to what wants you (`isCurrent`).
    func isListed(since: Date, expiry: DoneExpiry, now: Date,
                  activeOnly: Bool, includeRunning: Bool = false) -> Bool {
        guard self != .free else { return false }
        return !activeOnly || isCurrent(since: since, expiry: expiry, now: now, includeRunning: includeRunning)
    }

    /// What a terminal shows when its turn has ended but its Claude still runs a shell or an agent
    /// in the background (`BackgroundTasks`): the turn is over, the work is not, and "done" or "free"
    /// would be a lie. Only the idle states give way. A question or an error still wants you,
    /// whatever else runs, and `running` is already what it says.
    func settled(hasBackgroundWork: Bool) -> AttentionState {
        hasBackgroundWork && (self == .ready || self == .free) ? .running : self
    }

    /// Does reaching this state report something to you? Those are the states
    /// that arrive as a notification and can therefore be unread — a question,
    /// an error, a finished turn. `running` is the terminal accepting work you
    /// just gave it, and `free` is the absence of news.
    var isReport: Bool { self == .ready || self == .waiting || self == .error }

    /// Migrate old raw values: v0.1.x used "working/asking/done/free"; until
    /// v0.2.x "free" was folded into ready — now it's a state of its own.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        switch raw {
        case "running", "working": self = .running
        case "waiting", "asking": self = .waiting
        case "error": self = .error
        case "ready", "done": self = .ready
        default: self = .free   // "free" or anything unknown → idle
        }
    }

    // MARK: State machine (pure + unit-tested so the colors stay reliable)

    /// The state a Claude Code hook event transitions to (nil = no change).
    /// running = an agent turn is working, waiting = it needs you, ready = the
    /// turn finished (result to review), free = nothing pending for you.
    ///
    /// `source` is the SessionStart source (`startup`, `clear`, `resume`,
    /// `compact`, `fork`). A conversation that just began has nothing to review
    /// and nothing to answer, so it is free on its own evidence — `/clear`
    /// (SessionEnd `clear` + SessionStart `clear`) must land on gray even if one
    /// of the two events is lost. `compact` and `fork` are the exception: they
    /// happen *mid-turn*, so the running/waiting state must survive them.
    ///
    /// Three of these mappings are the answer to "does the indicator tell the
    /// truth", and each was wrong before:
    ///
    /// - **A tool call proves a turn is in flight.** `PreToolUse`/`PostToolUse`
    ///   are what clears a `waiting` you have already answered: granting a
    ///   permission produces no event of its own, so without them the terminal
    ///   kept asking until the whole turn ended.
    /// - **`SubagentStop` is not the end of a turn.** A `Task` subagent finishing
    ///   leaves the main agent working, so reporting "done, come and review"
    ///   there turned a busy terminal green mid-turn. Only `Stop` ends a turn.
    /// - **Not every `Notification` is a question.** Claude Code also fires one
    ///   after 60 s of idling at the prompt ("waiting for your input"), which is
    ///   not news: the terminal already reported whatever it reported, and
    ///   turning that blue invented a question nobody asked.
    ///
    /// Three more came from watching what Claude Code actually sends:
    ///
    /// - **A turn can die.** `StopFailure` replaces `Stop` when the turn ends on an API
    ///   error (a rate limit, an overload, a lost login). Without it the terminal stayed
    ///   `running` with nobody working; it is an `error` now, which waits for you.
    /// - **A tool that failed or was refused is still a step of the turn.**
    ///   `PostToolUseFailure` and `PermissionDenied` move it on like `PostToolUse`.
    /// - **A subagent's `Stop` is not the turn's.** An in-process teammate reports its own
    ///   `Stop` with an `agent_id`; the main agent works on.
    static func forHookEvent(
        _ event: String, source: String? = nil, message: String? = nil,
        notificationType: String? = nil, isSubagent: Bool = false
    ) -> AttentionState? {
        switch event {
        case "UserPromptSubmit", "PreToolUse", "PostToolUse",
             "PostToolUseFailure", "PermissionDenied": .running
        case "Notification": isQuestion(notificationType: notificationType, message: message) ? .waiting : nil
        case "PermissionRequest": .waiting
        case "Stop": isSubagent ? nil : .ready
        // Not Claude Code's: another agent's "the user stopped the turn" (`AgentHooks`).
        // Nothing was produced to review, so free, not ready — and only for a turn in
        // flight (`cancelEnds`): Droid's notice for it is also its idle nudge.
        case "TurnCancelled": isSubagent ? nil : .free
        case "StopFailure": isSubagent ? nil : .error
        case "SubagentStop": nil
        case "SessionEnd": .free
        case "SessionStart": (source == "compact" || source == "fork") ? nil : .free
        default: nil
        }
    }

    /// Pure: whether a cancelled turn (`TurnCancelled`) frees a terminal in `current`. Only a
    /// turn in flight or its question: a terminal that is done or free already stays as it is.
    static func cancelEnds(current: AttentionState) -> Bool {
        current == .running || current == .waiting
    }

    /// Pure: whether a terminal's tab shows `>_` instead of the free dot. A free terminal with no
    /// agent in it is a plain shell; a free terminal with one is an idle agent, and keeps the dot.
    /// Every other state has its own sprite, agent or not.
    static func showsShellMark(state: AttentionState, agentLive: Bool) -> Bool {
        state == .free && !agentLive
    }

    /// Pure: whether a terminal shows `>_` in the running colour instead of the robot. It runs a
    /// program in front of its shell (`k9s`, a port-forward; `AppState.foregroundPrograms`), and
    /// the robot means an agent at work. Shown wherever the terminal's state is drawn, the
    /// project panel included: no agent works there, wherever you look.
    static func showsProgramMark(state: AttentionState, programInFront: Bool) -> Bool {
        state == .running && programInFront
    }

    /// Pure: whether that program mark is a database (`Durable.isDatabase`): a client, or a tunnel
    /// to one. Same terminals as `showsProgramMark`, another sprite.
    static func showsDatabaseMark(state: AttentionState, programInFront: Bool, isDatabase: Bool) -> Bool {
        showsProgramMark(state: state, programInFront: programInFront) && isDatabase
    }

    /// The `notification_type`s that ask you something. Everything else Claude Code
    /// notifies about — the idle nudge, a login that worked, a quota that resumed, a
    /// subagent that finished, a plugin's own message — is news, not a question.
    static let askingNotificationTypes: Set<String> = [
        "permission_prompt", "elicitation_dialog", "elicitation_url_dialog", "agent_needs_input",
    ]

    /// Whether a `Notification` asks you something. Its `notification_type` says so; an
    /// older Claude Code sends none, and then only the idle nudge is known by its words.
    static func isQuestion(notificationType: String?, message: String?) -> Bool {
        if let notificationType { return askingNotificationTypes.contains(notificationType) }
        return !isIdleNudge(message)
    }

    /// The question a terminal is waiting on, as far as the hooks named it: which tool
    /// asked for permission, and that call's id when the event carried one.
    struct Question: Equatable {
        var tool: String?
        var toolUseID: String?

        /// The tool a permission `Notification` names: "Claude needs your permission to use
        /// Bash". Nil when the text says no tool.
        static func tool(inMessage message: String?) -> String? {
            guard let message,
                  let range = message.range(of: "permission to use ")
            else { return nil }
            let rest = message[range.upperBound...]
            let tool = rest.prefix { !$0.isWhitespace }
            return tool.isEmpty ? nil : String(tool)
        }
    }

    /// The events that report a tool call as done, one way or another.
    static let toolDoneEvents: Set<String> = ["PostToolUse", "PostToolUseFailure", "PermissionDenied"]

    /// Pure: whether a hook event leaves the question a terminal waits on standing.
    ///
    /// Tool events used to end every question, and two of them do not answer it:
    /// - **another tool finishing.** Claude runs tools in parallel, so one can finish while
    ///   another waits on your permission. Only the tool that asked ends the question: by its
    ///   call id when both events carry one, else by its name (a `PermissionRequest` has no id);
    /// - **a subagent at work.** A background subagent starting a tool says nothing about the
    ///   question the main agent asked.
    ///
    /// Anything else moves the terminal on as before: the main agent's next tool, your prompt,
    /// the end of the turn.
    static func questionStands(
        _ question: Question, after event: String,
        isSubagent: Bool, toolName: String?, toolUseID: String?
    ) -> Bool {
        // A question that names no tool (an elicitation, an agent asking for input) cannot be
        // matched: the main agent's tool events end it, as before; a subagent's do not.
        if question.tool == nil, question.toolUseID == nil {
            return isSubagent && (toolDoneEvents.contains(event) || event == "PreToolUse")
        }
        if toolDoneEvents.contains(event) {
            let same: Bool
            if let asked = question.toolUseID, let toolUseID {
                same = asked == toolUseID
            } else {
                same = question.tool != nil && question.tool == toolName
            }
            return !same
        }
        return isSubagent && (event == "PreToolUse" || event == "UserPromptSubmit")
    }

    /// Is this `Notification` merely "you left me hanging"? Claude Code sends one
    /// when the prompt has been idle for a minute, with the same event name it
    /// uses for a permission request. Matched on the message because that is the
    /// only thing that tells the two apart; anything unrecognized counts as a
    /// real request, since a missed question costs more than a spurious one.
    static func isIdleNudge(_ message: String?) -> Bool {
        guard let message else { return false }
        return message.range(of: "waiting for your input", options: .caseInsensitive) != nil
    }

    /// The state after a shell command finishes (OSC 133). The shell prints that
    /// mark right before its prompt, so the foreground job is over — and with it
    /// whatever `running` or `waiting` said about that job. A question the screen
    /// raised ("Do you want to continue? (y/n)"), a command you aborted: both end
    /// here, in the state the exit code names. Exit 130 (Ctrl+C) is a deliberate
    /// stop — e.g. killing a dev server — not an error and nothing to review: the
    /// terminal is free again.
    ///
    /// An earlier version kept `running`/`waiting` "so a command result does not
    /// stomp an agent turn". No such overlap exists — an agent in the foreground
    /// keeps the shell from printing a prompt — and the guard left a "?" on the
    /// screen for ever once a command had finished or been aborted.
    static func afterCommandFinish(exitCode: Int) -> AttentionState {
        if exitCode == 130 { return .free }
        return exitCode > 0 ? .error : .ready
    }

    /// The state a durable terminal moves to from what its tmux pane runs in front
    /// (`Durable.foregroundProgram`), or nil for no change. A shell sends no mark when a
    /// command *starts* that reaches us, so `k9s` or a `kubectl port-forward` left the
    /// terminal `free` — "take me" — for as long as it ran. A program in front is work in
    /// progress: `running`. A question (`waiting`) stays, it is on the screen.
    ///
    /// Only a program that has just appeared (`programAppeared`: none or another one on the
    /// last reading) raises it. A program that keeps running is no news, so "Mark as free"
    /// on a terminal with a port-forward in it stays what you decided.
    ///
    /// The way back is the shell's own: OSC 133 `D` names the result (`afterCommandFinish`).
    /// Only a shell that sends no `D` needs the pane: back at its prompt (`atPrompt`), a
    /// `running` this rule raised (`raisedByProgram`) becomes `free`.
    static func forForegroundProgram(
        _ current: AttentionState, programAppeared: Bool, atPrompt: Bool, raisedByProgram: Bool
    ) -> AttentionState? {
        if programAppeared {
            return [.free, .ready, .error].contains(current) ? .running : nil
        }
        return atPrompt && raisedByProgram && current == .running ? .free : nil
    }

    /// The state a saved terminal starts with after a restart. `running` and
    /// `waiting` describe a live process — a turn in flight, a question on its
    /// screen — and a restart ended it (a resumed Claude says what is true with
    /// its first hook), so they come back free instead of purple or blue for ever.
    /// A durable terminal whose agent survived in tmux keeps what it had. A saved
    /// report (`ready`, `error`) is a result nobody has looked at: it stays.
    static func afterRestart(_ saved: AttentionState, agentSurvived: Bool) -> AttentionState {
        switch saved {
        case .running, .waiting: agentSurvived ? saved : .free
        default: saved
        }
    }
}

#if canImport(SwiftUI)
/// "n sessions in this state" count badge — THE one way such a count is
/// rendered (project sidebar, notifications panel), so the state colors are
/// identical everywhere. Colors come solely from `AttentionState.tint`.
struct StateCountBadge: View {
    let state: AttentionState
    let count: Int

    var body: some View {
        Text("\(count)")
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(state.tint.opacity(0.18), in: Capsule())
            .foregroundStyle(state.tint)
            // A number in a colour needs the key at hand: "2 · Error".
            .help("\(count) · \(state.label)")
    }
}

/// The badge row for a set of terminals: errors, then questions, then results
/// nobody has looked at — in triage order, each in its own state colour. THE one
/// way a group of terminals is counted (a project row in the sidebar, a folder
/// row, a project header in the notifications panel), so the same project reads
/// the same wherever it is listed.
///
/// Pass only terminals that are allowed to speak — filter with `AppState.isMuted`
/// first, or a snoozed or parked project keeps a badge lit while it is meant to
/// be quiet.
struct StateSummaryBadges: View {
    let sessions: [TerminalSession]

    var body: some View {
        let errors = sessions.filter { $0.state == .error }.count
        let waiting = sessions.filter { $0.state == .waiting }.count
        // Only work you haven't looked at yet: a green badge that never clears
        // would just be "this project has terminals".
        let done = sessions.filter { $0.state == .ready && !$0.seen }.count
        return HStack(spacing: 4) {
            if errors > 0 { StateCountBadge(state: .error, count: errors) }
            if waiting > 0 { StateCountBadge(state: .waiting, count: waiting) }
            if done > 0 { StateCountBadge(state: .ready, count: done) }
        }
    }
}

/// "running" / "waiting for input" / "free" — THE one way a state is named on
/// screen (notifications panel, folder overview), so a chip always reads and
/// colors the same. Colors come solely from `AttentionState.tint`.
struct StateChip: View {
    let state: AttentionState
    /// "In the background" instead of "Running": the turn is over, the work is not.
    var inBackground = false

    var body: some View {
        Text(inBackground ? L10n.t(.stateBackground) : state.label)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(state.tint.opacity(0.16), in: Capsule())
            .foregroundStyle(state.tint)
    }
}
#endif

/// Named palette so colors persist as stable strings.
enum SessionColor: String, Codable, CaseIterable, Identifiable {
    case none, red, orange, yellow, green, teal, blue, purple, pink

    var id: String { rawValue }

    var color: Color? {
        switch self {
        case .none: nil
        case .red: .red
        case .orange: .orange
        case .yellow: .yellow
        case .green: .green
        case .teal: .teal
        case .blue: .blue
        case .purple: .purple
        case .pink: .pink
        }
    }
}

/// How a project used to show its terminals: one at a time, or all at once. Gone from the
/// project — a tab holds the split now — but old state files and saved arrangements still
/// carry it, and `cluster` becomes one tab with every terminal in it.
enum GroupViewMode: String, Codable {
    case tabs
    case cluster
}

/// Which coding agent a terminal is running. Claude Code reports its whole
/// lifecycle through hooks; other agents report less (or nothing) and lean on
/// screen detection, so the kind decides how much a hook event is worth.
///
/// Every kind but `codex` and `none` is hooked for its whole turn — prompt, question
/// (or a screen rule for one), end, failure — and `AgentHooks` turns its events into
/// Claude Code's names. Which files carry the hooks: `HookInstaller`.
enum AgentKind: String, Codable, CaseIterable {
    case claude
    case codex
    case gemini
    case qwen
    case copilot
    case cursor
    case grok
    case vibe
    case kimi
    case droid
    case auggie
    case cline
    /// A plain shell, or an agent we don't recognize.
    case none

    /// Display name — a proper noun, so deliberately not localized.
    var label: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .gemini: "Gemini CLI"
        case .qwen: "Qwen Code"
        case .copilot: "Copilot CLI"
        case .cursor: "Cursor CLI"
        case .grok: "Grok"
        case .vibe: "Mistral Vibe"
        case .kimi: "Kimi Code"
        case .droid: "Droid"
        case .auggie: "Auggie"
        case .cline: "Cline"
        case .none: "—"
        }
    }

    /// Whether this agent tells us about *every* state change (prompt
    /// submitted, question asked, turn finished, session ended). Only then are
    /// hooks the sole authority; otherwise the screen fills the gaps. Codex only
    /// claims its terminal; an agent whose hooks name no question has a screen rule
    /// for it, which may raise `waiting` under hook authority (`fromScreen`).
    var reportsFullLifecycle: Bool { self != .codex && self != .none }

    /// The names the agent's process has in `ps` / tmux's `pane_current_command`. A node
    /// agent shows as `node` until its first hook claims the terminal.
    var processNames: [String] {
        switch self {
        case .claude: ["claude"]
        case .codex: ["codex"]
        case .gemini: ["gemini"]
        case .qwen: ["qwen"]
        case .copilot: ["copilot"]
        case .cursor: ["cursor-agent"]
        case .grok: ["grok"]
        case .vibe: ["vibe", "vibe-rs"]
        case .kimi: ["kimi", "kimi-code"]
        case .droid: ["droid"]
        case .auggie: ["auggie"]
        case .cline: ["cline"]
        case .none: []
        }
    }

    /// The shell line that resumes this agent's conversation `id` in its folder, or nil
    /// when the agent has no such command (or we do not know it for sure). Claude Code has
    /// its own chain with fallbacks (`RestoreCommand`). `id` must be safe to interpolate.
    func resumeCommand(id: String) -> String? {
        guard RestoreCommand.isSafeSessionID(id) else { return nil }
        switch self {
        case .codex: return "codex resume \(id)"
        case .gemini: return "gemini --resume \(id)"
        case .qwen: return "qwen --resume \(id)"
        case .copilot: return "copilot --resume \(id)"
        case .cursor: return "cursor-agent --resume=\(id)"
        case .grok: return "grok --resume \(id)"
        case .kimi: return "kimi --session \(id)"
        case .cline: return "cline --id \(id)"
        case .droid: return "droid --resume \(id)"
        // `--session` takes a session file, or an id (or its prefix).
        case .auggie: return "auggie --session \(id)"
        case .claude, .vibe, .none: return nil
        }
    }

    /// Parse the label a hook script sends us.
    init(hookLabel: String?) {
        self = AgentKind(rawValue: (hookLabel ?? "").lowercased()) ?? .none
    }

    /// An agent this build does not know (a state file from a newer one) is no agent —
    /// never a reason to drop the whole workspace.
    init(from decoder: Decoder) throws {
        self = AgentKind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .none
    }
}

extension TerminalSession {
    /// What a reopened terminal (⌃⌘T) takes over from the one that was closed: where it was and
    /// what the user set on it. Not its id, its state or its agent: the reopened one starts fresh,
    /// and an agent comes back only through `claude --resume`.
    func reopened(into fresh: TerminalSession) -> TerminalSession {
        var session = fresh
        session.workingDirectory = workingDirectory
        session.currentDirectory = currentDirectory
        session.customTitle = customTitle
        session.color = color
        session.tags = tags
        session.startupCommand = startupCommand
        session.note = note
        session.resumeClaudeOnRestore = resumeClaudeOnRestore
        return session
    }
}

struct TerminalSession: Identifiable, Codable, Equatable {
    let id: UUID
    var groupID: UUID
    var workingDirectory: String
    var currentDirectory: String  // live, updated via OSC pwd reports
    var customTitle: String?
    var oscTitle: String?         // title reported by the shell/program
    var color: SessionColor = .none
    /// The agent last seen in this terminal. Persisted so the inbox still knows
    /// what a restored terminal runs before its first hook arrives.
    var agentKind: AgentKind = .none
    var claudeSessionID: String?
    /// The conversation Planchette ended because the terminal sat idle (`ClaudeSleep`), to be
    /// resumed when you come back to the terminal. Nil while nothing sleeps here.
    var sleepingClaudeID: String?
    /// The `/rename` name of the conversation in `renamedTranscript`, kept here because the
    /// transcript sweep reads only its last 512 KB (`TranscriptScan.keepingRename`).
    var renamedTitle: String?
    var renamedTranscript: String?
    var startupCommand: String?   // re-run after restore (e.g. `npm run dev`)
    var resumeClaudeOnRestore: Bool = true
    /// This terminal runs its shell inside tmux, so the agent survives a quit,
    /// a crash and Install & Relaunch (see Durable.swift). Fixed at creation:
    /// the multiplexer has to be there from the first process, so flipping it
    /// on a live terminal would do nothing until it is closed and reopened.
    var durable: Bool = false

    // Attention (persisted so a restart doesn't lose the inbox)
    var state: AttentionState = .free
    var stateSince: Date = .init()
    var lastMessage: String?
    /// What I asked the agent to do — first line of the last submitted prompt.
    /// The instant, deterministic answer to "working on WHAT?".
    var currentTask: String?
    /// The prompt this conversation opened with — the assignment. Kept beside
    /// the last one because they answer different questions: a session that has
    /// been going for an hour has long stopped repeating what it is *for*, and
    /// "ja, mach" is a poor name for a terminal. Set once per conversation and
    /// cleared with `currentTask` when the conversation ends (`SessionEnd`, a
    /// `/clear`), so it can never name work that is over.
    var firstTask: String?
    /// False when this terminal finished something you have not looked at yet.
    /// `ready` alone means "a turn ended at some point"; unseen `ready` is the
    /// honest answer to "what is waiting for my review?" (herdr calls it `done`
    /// as opposed to `idle`). Only set for work that finished in the background —
    /// watching a turn finish counts as having seen it.
    var seen: Bool = true

    // Tags: what should happen with this terminal ("to test", "review", …)
    var tags: [String] = []

    /// "Not now — remind me then." Until this moment the terminal is out of the
    /// inbox, the badges and every notification (see `AppState.isSnoozed`); when
    /// it passes, one reminder brings it back. Nil = not snoozed.
    var snoozedUntil: Date?

    /// Your own words about this terminal ("waits for the API fix", "demo on
    /// Friday"). Never written by the app — it is the one line here that only
    /// you can say, so nothing clears it but you.
    var note: String?

    /// The notepad of this terminal (`Notepad.swift`): one line is one prompt. Only written to
    /// disk — while the app runs the text lives in `AppState.notepadText`, so typing in it does
    /// not redraw the window. Never written by the app: it is yours.
    var notepad: String?
    /// What left the notepad last: prompts sent, lines deleted (`NotepadHistory`). Like `notepad`,
    /// only written to disk; while the app runs it lives in `AppState.notepadHistory`.
    var notepadHistory: [NotepadHistoryEntry]?

    /// A main terminal: it carries a star and stays under its project even while the project is
    /// folded — the one you come back to, a click away. Yours: never set by the app.
    var isMain = false

    // AI assist
    var transcriptPath: String?   // Claude transcript JSONL, from hook events
    var aiSummary: String?        // one-liner, only when AI assist is enabled
    var aiTopic: String?          // one-word topic label for grouping

    static let suggestedTags = ["to test", "review", "blocked", "wip"]

    init(id: UUID = UUID(), groupID: UUID, workingDirectory: String) {
        self.id = id
        self.groupID = groupID
        self.workingDirectory = workingDirectory
        self.currentDirectory = workingDirectory
    }

    // Backwards-compatible decoding: every field added after v1 falls back to
    // its default when missing in an older state.json.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        groupID = try c.decode(UUID.self, forKey: .groupID)
        workingDirectory = try c.decode(String.self, forKey: .workingDirectory)
        currentDirectory = try c.decodeIfPresent(String.self, forKey: .currentDirectory) ?? workingDirectory
        customTitle = try c.decodeIfPresent(String.self, forKey: .customTitle)
        oscTitle = try c.decodeIfPresent(String.self, forKey: .oscTitle)
        color = try c.decodeIfPresent(SessionColor.self, forKey: .color) ?? .none
        agentKind = try c.decodeIfPresent(AgentKind.self, forKey: .agentKind) ?? .none
        claudeSessionID = try c.decodeIfPresent(String.self, forKey: .claudeSessionID)
        sleepingClaudeID = try? c.decodeIfPresent(String.self, forKey: .sleepingClaudeID)
        renamedTitle = try? c.decodeIfPresent(String.self, forKey: .renamedTitle)
        renamedTranscript = try? c.decodeIfPresent(String.self, forKey: .renamedTranscript)
        startupCommand = try c.decodeIfPresent(String.self, forKey: .startupCommand)
        resumeClaudeOnRestore = try c.decodeIfPresent(Bool.self, forKey: .resumeClaudeOnRestore) ?? true
        durable = try c.decodeIfPresent(Bool.self, forKey: .durable) ?? false
        state = try c.decodeIfPresent(AttentionState.self, forKey: .state) ?? .free
        stateSince = try c.decodeIfPresent(Date.self, forKey: .stateSince) ?? Date()
        lastMessage = try c.decodeIfPresent(String.self, forKey: .lastMessage)
        currentTask = try c.decodeIfPresent(String.self, forKey: .currentTask)
        firstTask = try c.decodeIfPresent(String.self, forKey: .firstTask)
        seen = try c.decodeIfPresent(Bool.self, forKey: .seen) ?? true
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        snoozedUntil = try c.decodeIfPresent(Date.self, forKey: .snoozedUntil)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        notepad = try c.decodeIfPresent(String.self, forKey: .notepad)
        notepadHistory = NotepadHistory.readable(
            try? c.decodeIfPresent([NotepadHistory.Lenient].self, forKey: .notepadHistory))
        isMain = (try? c.decodeIfPresent(Bool.self, forKey: .isMain)) ?? false
        transcriptPath = try c.decodeIfPresent(String.self, forKey: .transcriptPath)
        aiSummary = try c.decodeIfPresent(String.self, forKey: .aiSummary)
        aiTopic = try c.decodeIfPresent(String.self, forKey: .aiTopic)
    }

    /// The terminal names itself: `NIE-1902 · Add the format switch` — the
    /// ticket of its checkout plus the work it was given. A manual name always
    /// wins; below that it is ticket + work, where the work is the task from the
    /// last submitted prompt, or failing that the title the program reports.
    ///
    /// The task outranks the OSC title deliberately: the terminal's program
    /// rewrites its title constantly (and often to the same thing in every tab
    /// of a repo), while the task is what *you* sent this terminal to do and
    /// stays put until you send it something else.
    var displayTitle: String {
        if let customTitle, !customTitle.isEmpty { return customTitle }
        let work = currentTask.flatMap { Titles.taskLabel($0) } ?? reportedTitle
        if let auto = Titles.autoTitle(ticket: ticket, work: work) { return auto }
        return fallbackTitle
    }

    /// Nothing to go on: a free terminal says so, otherwise it is its folder.
    var fallbackTitle: String {
        state == .free ? L10n.t(.free) : (currentDirectory as NSString).lastPathComponent
    }

    /// The ticket of the checkout this terminal sits in, when its branch names
    /// one (`marcello/feat/NIE-123-x` → `NIE-123`).
    var ticket: String? { Titles.ticket(forDirectory: currentDirectory) }

    /// What names this terminal in a list that shows its path on the same row: a
    /// manual rename if there is one, otherwise the ticket. Nil when there is
    /// neither — then the path names it on its own, and inventing a name from the
    /// task would only repeat the row below it.
    /// `ticket` is the ticket of this terminal's branch: the caller passes the one it
    /// already knows (`AppState.ticket(of:)`), so no row walks the file system.
    func rowName(ticket: String?) -> String? {
        if let customTitle, !customTitle.isEmpty { return customTitle }
        return ticket
    }

    /// The title the running program reports (OSC 0/2), cleaned up — nil when it
    /// says nothing worth showing.
    var reportedTitle: String? {
        guard let oscTitle else { return nil }
        let cleaned = Self.cleanedTitle(oscTitle)
        // Skip the shell's default prompt (user@host:path) — it's not a name.
        guard !cleaned.isEmpty, !Titles.looksLikeShellPrompt(cleaned) else { return nil }
        return cleaned
    }

    /// A reported title without its leading status glyph (Claude Code prefixes
    /// "✳ "/"●", which reads as a stray star/dot next to the name).
    ///
    /// Applied when the title is *stored*, not only when it is shown: programs
    /// animate that glyph (a braille spinner is the usual one) while they work,
    /// and every frame arrived as a "changed" title — a full SwiftUI refresh and
    /// a state.json rewrite per frame, per busy terminal, for a name that never
    /// changed. Cleaned first, a glyph-only change is equal to what is stored and
    /// `AppState.update` drops it.
    static func cleanedTitle(_ raw: String) -> String {
        String(raw.drop(while: { $0.isSymbol || $0.isWhitespace }))
            .trimmingCharacters(in: .whitespaces)
    }

    /// Last two path components, full path shown on hover.
    var shortPath: String { Titles.shortPath(currentDirectory) }

    /// What this terminal currently reports: for waiting/error the question or
    /// the error itself, otherwise what it works on (the AI summary when there
    /// is one). Nil when there is nothing real to say — the state chip already
    /// names the state, and "free" has no message worth a line.
    var notificationLine: String? {
        let line: String? = switch state {
        case .waiting, .error: lastMessage ?? currentTask
        case .free: nil
        case .running, .ready: aiSummary ?? currentTask ?? lastMessage
        }
        return (line?.isEmpty ?? true) ? nil : line
    }

    /// Is this terminal's last report still unread? `ready`/`waiting`/`error` are
    /// the states that report something; `running` and `free` are not news, so
    /// they are never unread.
    var isUnread: Bool { !seen && state.isReport }

    /// What a notification row leads with: the prompt I last submitted. The
    /// agent's own message ("Claude is waiting for your input") is deliberately
    /// not it — that only repeats the state the row's badge already names, while
    /// the prompt says what the question is *about*. A terminal that was never
    /// given a prompt falls back to what it last said, then to the AI summary, so
    /// the row is never blank. The full message stays one hover away.
    var promptLine: String? {
        let line = currentTask ?? lastMessage ?? aiSummary
        return (line?.isEmpty ?? true) ? nil : line
    }

    /// Condense a submitted prompt to a one-line task label ("working on …").
    static func taskLine(fromPrompt prompt: String) -> String? {
        let line = prompt.split(whereSeparator: \.isNewline).first.map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        guard !line.isEmpty else { return nil }
        return line.count > 120 ? String(line.prefix(119)) + "…" : line
    }
}

/// "What happened here lately" — the newest reports of a set of terminals,
/// newest first. Pure, so the folder overview's feed is unit-tested rather than
/// eyeballed. Terminals with nothing to report are left out: a feed that lists
/// idle shells is a terminal list with timestamps, not a feed.
enum ActivityFeed {
    static func entries(_ sessions: [TerminalSession], limit: Int = 6) -> [TerminalSession] {
        sessions
            .filter { $0.notificationLine != nil }
            .sorted { $0.stateSince > $1.stateSince }
            .prefix(limit)
            .map { $0 }
    }
}

/// Where a dragged terminal is dropped relative to a target pane.
enum LayoutEdge { case top, bottom, left, right }

/// A recursive split arrangement of terminals — one tab of a project (like iTerm2's
/// split panes). `row` lays children left→right, `column` top→bottom.
indirect enum SplitLayout: Codable, Equatable {
    case leaf(UUID)               // a terminal session
    case row([SplitLayout])       // horizontal splits
    case column([SplitLayout])    // vertical splits

    var leaves: [UUID] {
        switch self {
        case .leaf(let id): [id]
        case .row(let c), .column(let c): c.flatMap(\.leaves)
        }
    }

    /// Identity for SwiftUI's ForEach. Derived from the node's leaves so a view's
    /// @State (e.g. the drop highlight) follows its content when panes reorder,
    /// instead of leaking to whatever lands at the same index. Unique among
    /// siblings because a leaf can only appear in one child.
    var stableID: String { leaves.map(\.uuidString).joined(separator: "+") }

    /// Remove a leaf, collapsing empty/single-child nodes.
    func removingLeaf(_ id: UUID) -> SplitLayout? {
        switch self {
        case .leaf(let l): return l == id ? nil : self
        case .row(let c):
            let n = c.compactMap { $0.removingLeaf(id) }
            return n.isEmpty ? nil : (n.count == 1 ? n[0] : .row(n))
        case .column(let c):
            let n = c.compactMap { $0.removingLeaf(id) }
            return n.isEmpty ? nil : (n.count == 1 ? n[0] : .column(n))
        }
    }

    /// Split the target leaf, placing `newID` on the given edge.
    func splitting(_ target: UUID, with newID: UUID, edge: LayoutEdge) -> SplitLayout {
        inserting(.leaf(newID), besides: target, edge: edge)
    }

    /// Flatten nested same-axis nodes and collapse singletons.
    func normalized() -> SplitLayout {
        func flatten(_ children: [SplitLayout], isRow: Bool) -> [SplitLayout] {
            var out: [SplitLayout] = []
            for child in children.map({ $0.normalized() }) {
                switch child {
                case .row(let g) where isRow: out.append(contentsOf: g)
                case .column(let g) where !isRow: out.append(contentsOf: g)
                default: out.append(child)
                }
            }
            return out
        }
        switch self {
        case .leaf: return self
        case .row(let c):
            let f = flatten(c, isRow: true); return f.count == 1 ? f[0] : .row(f)
        case .column(let c):
            let f = flatten(c, isRow: false); return f.count == 1 ? f[0] : .column(f)
        }
    }

    /// Ensure the tree contains exactly `ids` (append new, drop removed).
    func synced(to ids: [UUID]) -> SplitLayout {
        var tree: SplitLayout? = self
        for gone in leaves where !ids.contains(gone) { tree = tree?.removingLeaf(gone) }
        var result = tree ?? .row(ids.isEmpty ? [] : [.leaf(ids[0])])
        let present = Set(result.leaves)
        for id in ids where !present.contains(id) {
            result = (result.normalized().appendingRight(id))
        }
        return result.normalized()
    }

    private func appendingRight(_ id: UUID) -> SplitLayout {
        switch self {
        case .row(let c): return .row(c + [.leaf(id)])
        default: return .row([self, .leaf(id)])
        }
    }
}

struct SessionGroup: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var color: SessionColor = .none
    var favorite: Bool = false   // "Hauptprojekt": high priority
    /// Every terminal of the project, in the order of the tab strip (pane by pane within a tab).
    var sessionIDs: [UUID] = []
    /// The terminal that has the keyboard: the focused pane of the current tab.
    var activeSessionID: UUID?
    /// The tab strip: one split tree per tab (see `TabStrip`). `nil` is a project that never
    /// split anything — one tab per terminal. Read it through `AppState.tabs(of:)`, which
    /// keeps it in step with `sessionIDs`.
    var tabs: [SplitLayout]?
    /// The terminal whose name each tab carries (see `TabStrip.speaker`): one per tab. Empty in a
    /// state from before tabs had a title of their own — every tab then carries its first terminal's.
    var tabAnchors: [UUID] = []
    /// Set when this project is a git worktree Planchette created: the checkout
    /// path, so closing the project can offer to remove it again. Optional, so
    /// older state decodes unchanged.
    var worktreePath: String?
    /// The repo the worktree belongs to — `git worktree remove` has to run there.
    var worktreeRepoRoot: String?
    /// Snooze for the whole project: every terminal in it is quiet until then
    /// (see `TerminalSession.snoozedUntil`). Optional, so older state decodes.
    var snoozedUntil: Date?
    /// Parked. An inactive project is one you are not working on: it keeps its
    /// terminals and its place in the sidebar, reads dimmed, and is silent —
    /// out of the counts, the badges, the inbox and every notification, exactly
    /// like a snooze that does not end on its own. Marking it inactive also marks
    /// its terminals free, so it does not go quiet while still claiming to have
    /// something for you. Default true: every project ever persisted was active.
    var active: Bool = true

    init(id: UUID = UUID(), name: String) {
        self.id = id
        self.name = name
    }

    /// Keys of state written before tabs held splits; read to migrate, never written.
    private enum LegacyKeys: String, CodingKey {
        case viewMode, clusterLayout
    }

    // Custom, so a state written before a field existed still decodes — the
    // synthesized decoder demands every non-optional key (see ProjectFolder).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        color = try c.decodeIfPresent(SessionColor.self, forKey: .color) ?? .none
        favorite = try c.decodeIfPresent(Bool.self, forKey: .favorite) ?? false
        sessionIDs = try c.decodeIfPresent([UUID].self, forKey: .sessionIDs) ?? []
        activeSessionID = try c.decodeIfPresent(UUID.self, forKey: .activeSessionID)
        tabs = try c.decodeIfPresent([SplitLayout].self, forKey: .tabs)
        tabAnchors = (try? c.decodeIfPresent([UUID].self, forKey: .tabAnchors)) ?? []
        if tabs == nil {
            // A project saved in cluster mode: everything on screen at once is one tab.
            let legacy = try decoder.container(keyedBy: LegacyKeys.self)
            let mode = (try? legacy.decodeIfPresent(GroupViewMode.self, forKey: .viewMode)) ?? nil
            if mode == .cluster, !sessionIDs.isEmpty {
                let stored = (try? legacy.decodeIfPresent(SplitLayout.self, forKey: .clusterLayout)) ?? nil
                tabs = [(stored ?? .row(sessionIDs.map { SplitLayout.leaf($0) })).synced(to: sessionIDs)]
            }
        }
        worktreePath = try c.decodeIfPresent(String.self, forKey: .worktreePath)
        worktreeRepoRoot = try c.decodeIfPresent(String.self, forKey: .worktreeRepoRoot)
        snoozedUntil = try c.decodeIfPresent(Date.self, forKey: .snoozedUntil)
        active = try c.decodeIfPresent(Bool.self, forKey: .active) ?? true
    }
}

/// A named box of projects in one window's sidebar ("myposter", "side"). It
/// owns the order of the projects inside it; projects listed in no folder stay
/// at the top level. Deliberately per window (`WindowModel.folders`): the
/// sidebar is a per-window view, and moving a project to another window means
/// putting it somewhere else.
struct ProjectFolder: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var color: SessionColor = .none
    /// Collapsed in the sidebar. Persisted — a folder you closed stays closed.
    var collapsed: Bool = false
    var groupIDs: [UUID] = []

    init(id: UUID = UUID(), name: String) {
        self.id = id
        self.name = name
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        color = try c.decodeIfPresent(SessionColor.self, forKey: .color) ?? .none
        collapsed = try c.decodeIfPresent(Bool.self, forKey: .collapsed) ?? false
        groupIDs = try c.decodeIfPresent([UUID].self, forKey: .groupIDs) ?? []
    }
}

/// One app window: owns a set of groups and its own selection. Groups can be
/// moved to a new window and windows merged back together.
struct WindowModel: Identifiable, Codable, Equatable {
    let id: UUID
    var groupIDs: [UUID] = []
    var selectedGroupID: UUID?
    /// Named boxes over this window's projects, in sidebar order. A project may
    /// appear in at most one of them; `AppState.sanitizeWindows` enforces that.
    var folders: [ProjectFolder] = []
    /// The folder whose overview page fills the main area. Set by clicking a
    /// folder in the sidebar and cleared the moment a project or terminal is
    /// picked: the overview is a place you pass through on the way to a tab,
    /// never a second thing shown beside one. `selectedGroupID` is deliberately
    /// left standing while it is set, so leaving the overview lands back on the
    /// project you came from.
    var selectedFolderID: UUID?
    /// The selected project shows its overview page (every tab as a card)
    /// instead of a terminal. Set by clicking the project row itself — unless
    /// the project holds one terminal, which that click opens (`AppState.openProject`)
    /// — and cleared by anything that picks a tab: the same pass-through rule as
    /// the folder overview.
    var showsProjectOverview: Bool = false
    /// The to-do board fills the main area (`TodoBoardView`). The same pass-through rule:
    /// picking a project, a terminal or a folder leaves it.
    var showsTodos: Bool = false

    init(id: UUID = UUID()) {
        self.id = id
    }

    /// Show a project — the only way `selectedGroupID` changes, so a project and
    /// a folder overview can never both claim the main area.
    mutating func selectGroup(_ id: UUID) {
        selectedGroupID = id
        selectedFolderID = nil
        showsProjectOverview = false
        showsTodos = false
    }

    /// Show a project as its overview page rather than one of its terminals.
    mutating func showProjectOverview(_ id: UUID) {
        selectedGroupID = id
        selectedFolderID = nil
        showsProjectOverview = true
        showsTodos = false
    }

    /// Does a click on a project's own row open its overview page? Not when the project holds a
    /// single terminal: the page would be one card standing between you and that terminal. A project
    /// with none yet (the page has the button that adds one) or with several gets the page.
    static func opensOverview(terminalCount: Int) -> Bool { terminalCount != 1 }

    // Custom, so a state written before folders existed still decodes (the
    // synthesized decoder would demand the key).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        groupIDs = try c.decodeIfPresent([UUID].self, forKey: .groupIDs) ?? []
        selectedGroupID = try c.decodeIfPresent(UUID.self, forKey: .selectedGroupID)
        folders = try c.decodeIfPresent([ProjectFolder].self, forKey: .folders) ?? []
        selectedFolderID = try c.decodeIfPresent(UUID.self, forKey: .selectedFolderID)
        showsProjectOverview = try c.decodeIfPresent(Bool.self, forKey: .showsProjectOverview) ?? false
        showsTodos = try c.decodeIfPresent(Bool.self, forKey: .showsTodos) ?? false
    }

    /// The folder holding this project, if any.
    func folder(of groupID: UUID) -> ProjectFolder? {
        folders.first { $0.groupIDs.contains(groupID) }
    }

    /// Projects that are in no folder — shown at the sidebar's top level.
    var looseGroupIDs: [UUID] {
        let filed = Set(folders.flatMap(\.groupIDs))
        return groupIDs.filter { !filed.contains($0) }
    }

    /// Move projects into `folderID` (nil = out of every folder, back to the top
    /// level), landing before `before` or at the end. One operation for both
    /// halves of a sidebar drag: which box a project is in, and where in it —
    /// dropping on a folder means "into this folder", dropping on a project
    /// means "next to this one, wherever it lives".
    ///
    /// The moved projects keep their relative order, and `ids` may name several:
    /// a drag of a multi-selection is one move, not n moves.
    mutating func move(_ ids: [UUID], toFolder folderID: UUID?, before: UUID? = nil) {
        // Only projects of this window, in the window's own order.
        let moving = groupIDs.filter { ids.contains($0) }
        guard !moving.isEmpty else { return }
        // Dropped on one of the projects being dragged: there is no "before
        // itself" to land on, and treating it as "at the end" would reshuffle
        // the list for a gesture that meant nothing.
        if let before, moving.contains(before) { return }
        for idx in folders.indices {
            folders[idx].groupIDs.removeAll { moving.contains($0) }
        }
        if let folderID, let fidx = folders.firstIndex(where: { $0.id == folderID }) {
            var target = folders[fidx].groupIDs
            // A `before` from another folder (or none) means "at the end".
            let at = before.flatMap { target.firstIndex(of: $0) } ?? target.count
            target.insert(contentsOf: moving, at: at)
            folders[fidx].groupIDs = target
        } else {
            var loose = looseGroupIDs.filter { !moving.contains($0) }
            let at = before.flatMap { loose.firstIndex(of: $0) } ?? loose.count
            loose.insert(contentsOf: moving, at: at)
            groupIDs = folders.flatMap(\.groupIDs) + loose
            return
        }
        normalizeGroupOrder()
    }

    /// Drag-and-drop: put folder `id` before folder `before` (nil = at the end). The filed
    /// projects follow their folders, so the project order is brought along.
    mutating func moveFolder(_ id: UUID, before: UUID?) {
        guard id != before, let from = folders.firstIndex(where: { $0.id == id }) else { return }
        var rest = folders
        let folder = rest.remove(at: from)
        let at = before.flatMap { target in rest.firstIndex { $0.id == target } } ?? rest.count
        rest.insert(folder, at: at)
        guard rest.map(\.id) != folders.map(\.id) else { return }
        folders = rest
        normalizeGroupOrder()
    }

    /// `groupIDs` mirrors the sidebar: filed projects first (in folder order),
    /// then the loose ones. Keeping the two in step is what lets `looseGroupIDs`
    /// carry the top-level order without a second list to maintain.
    mutating func normalizeGroupOrder() {
        let filed = folders.flatMap(\.groupIDs)
        let filedSet = Set(filed)
        groupIDs = filed + groupIDs.filter { !filedSet.contains($0) }
    }
}

/// Persisted snapshot of everything.
struct PersistedState: Codable {
    var groups: [SessionGroup] = []
    var sessions: [TerminalSession] = []
    var windows: [WindowModel] = []
    var selectedGroupID: UUID?   // legacy (pre-multi-window)
    var aiEnabled: Bool = false
    var language: AppLanguage = .system
    var appearance: AppAppearance = .system
    var autoUpdateCheck: Bool = true
    /// Ask before restoring the last session at launch (default off: it is restored without asking).
    var askBeforeRestore: Bool = false
    /// Whether new terminals are created durable (tmux-backed). On by default
    /// since 0.2.24, with its cost stated in Settings: tmux cannot pass the
    /// terminal's keyboard protocol through, so `Shift+Enter` and friends reach an
    /// agent as a plain `Enter` (verified against tmux 3.7b at both
    /// `extended-keys on` and `always`). A stored `false` is a choice the user
    /// made and survives; only a state that never carried the key comes up on.
    var durableTerminals: Bool = true
    /// Kept only so states written by 0.2.13 still decode. That version briefly
    /// forced the setting on; nothing acts on this now.
    var durableDefaultApplied: Bool = true
    /// Whether a collapsed sidebar project still lists its terminals with an
    /// unread question or error. On by default, like every other setting.
    var peekCollapsedProjects: Bool = true
    /// How long a terminal keeps its done check before it goes back to free.
    var doneExpiry: DoneExpiry = .default
    /// Which extra details the project panel shows (Settings → Project panel).
    var sidebarDetails = SidebarDetails()
    /// The tags a terminal's Tags menu offers, in the user's order (Settings →
    /// Project panel → Tags). A state that never carried the key gets the four
    /// suggestions; an empty list is a choice and stays empty.
    var tagList: [String] = TagList.defaults
    /// The keys that open the search from anywhere (Settings → Shortcuts). Shift
    /// twice until the user picks something else.
    var searchShortcut: SearchShortcut = .default
    /// The menu keys the user changed (Settings → Shortcuts). Empty: every key is the default.
    var shortcuts = ShortcutBook()
    /// The IDE the "look at code" button always opens, once chosen in its
    /// menu. Nil = never chosen — the button follows whatever IDE is running.
    var defaultIDEBundleID: String?
    /// Whether the one question about the macOS Space setting was asked.
    var askedAboutSpaceSwitching: Bool = false
    /// What the user has already been told (welcome, durable terminals prompt).
    var onboarding = OnboardingState()
    /// What names a tab and what else it carries (Settings → Tabs).
    var tabLayout = TabLayout()
    /// Where a project's color shows and how strong it is (Settings → General → Project color).
    var projectColor = ProjectColorLook()
    /// A terminal with a shell or an agent running in the background shows as running once its turn has ended.
    var backgroundCountsAsRunning = true
    /// Whether the notepad is open and how wide (see `NotepadLook`).
    var notepad = NotepadLook()
    /// The review of each pull request that asked the user for one (the Reviews
    /// mode of the notifications panel), keyed by the PR's URL.
    var reviews: [String: ReviewRecord] = [:]
    /// The Reviews mode (alpha): off by default, and for a state that never carried the key.
    var reviewsEnabled = false
    /// The to-do board (`TodoBoard`).
    var todos = TodoBoard()
    /// The to-do board's button (Settings): off by default, and for a state that never carried the key.
    var todosEnabled = false
    /// The dev-server port chips (Settings): on by default, and for a state that never carried the key.
    var devServerLinksEnabled = true
    /// When a card moves to `done` on its own (Settings): never by default.
    var todoAutoDone = TodoAutoDone.never
    var todoistFilter = ""
    /// When idle Claude sessions are put to sleep (Settings): never by default.
    var claudeSleep = ClaudeSleep.off
    /// The Jira panel (Settings): off by default.
    var jiraEnabled = false
    /// The Jira site, account, queries and panel (`JiraLook`); the token is in the Keychain.
    var jira = JiraLook()

    init(
        groups: [SessionGroup],
        sessions: [TerminalSession],
        windows: [WindowModel],
        aiEnabled: Bool,
        language: AppLanguage,
        appearance: AppAppearance,
        autoUpdateCheck: Bool,
        askBeforeRestore: Bool = false,
        durableTerminals: Bool,
        durableDefaultApplied: Bool = true,
        peekCollapsedProjects: Bool = true,
        doneExpiry: DoneExpiry = .default,
        sidebarDetails: SidebarDetails = SidebarDetails(),
        tagList: [String] = TagList.defaults,
        searchShortcut: SearchShortcut = .default,
        shortcuts: ShortcutBook = ShortcutBook(),
        defaultIDEBundleID: String? = nil,
        askedAboutSpaceSwitching: Bool = false,
        onboarding: OnboardingState = OnboardingState(),
        tabLayout: TabLayout = TabLayout(),
        projectColor: ProjectColorLook = ProjectColorLook(),
        backgroundCountsAsRunning: Bool = true,
        notepad: NotepadLook = NotepadLook(),
        reviews: [String: ReviewRecord] = [:],
        reviewsEnabled: Bool = false,
        todos: TodoBoard = TodoBoard(),
        todosEnabled: Bool = false,
        devServerLinksEnabled: Bool = true,
        todoAutoDone: TodoAutoDone = .never,
        todoistFilter: String = "",
        claudeSleep: ClaudeSleep = .off,
        jiraEnabled: Bool = false,
        jira: JiraLook = JiraLook()
    ) {
        self.durableDefaultApplied = durableDefaultApplied
        self.groups = groups
        self.sessions = sessions
        self.windows = windows
        self.aiEnabled = aiEnabled
        self.language = language
        self.appearance = appearance
        self.autoUpdateCheck = autoUpdateCheck
        self.askBeforeRestore = askBeforeRestore
        self.durableTerminals = durableTerminals
        self.peekCollapsedProjects = peekCollapsedProjects
        self.doneExpiry = doneExpiry
        self.sidebarDetails = sidebarDetails
        self.tagList = tagList
        self.searchShortcut = searchShortcut
        self.shortcuts = shortcuts
        self.defaultIDEBundleID = defaultIDEBundleID
        self.askedAboutSpaceSwitching = askedAboutSpaceSwitching
        self.onboarding = onboarding
        self.tabLayout = tabLayout
        self.projectColor = projectColor
        self.backgroundCountsAsRunning = backgroundCountsAsRunning
        self.notepad = notepad
        self.reviews = reviews
        self.reviewsEnabled = reviewsEnabled
        self.todos = todos
        self.todosEnabled = todosEnabled
        self.devServerLinksEnabled = devServerLinksEnabled
        self.todoAutoDone = todoAutoDone
        self.todoistFilter = todoistFilter
        self.claudeSleep = claudeSleep
        self.jiraEnabled = jiraEnabled
        self.jira = jira
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        groups = try c.decodeIfPresent([SessionGroup].self, forKey: .groups) ?? []
        sessions = try c.decodeIfPresent([TerminalSession].self, forKey: .sessions) ?? []
        windows = try c.decodeIfPresent([WindowModel].self, forKey: .windows) ?? []
        selectedGroupID = try c.decodeIfPresent(UUID.self, forKey: .selectedGroupID)
        aiEnabled = try c.decodeIfPresent(Bool.self, forKey: .aiEnabled) ?? true
        language = try c.decodeIfPresent(AppLanguage.self, forKey: .language) ?? .system
        appearance = try c.decodeIfPresent(AppAppearance.self, forKey: .appearance) ?? .system
        autoUpdateCheck = try c.decodeIfPresent(Bool.self, forKey: .autoUpdateCheck) ?? true
        askBeforeRestore = (try? c.decodeIfPresent(Bool.self, forKey: .askBeforeRestore)) ?? false
        durableTerminals = try c.decodeIfPresent(Bool.self, forKey: .durableTerminals) ?? true
        durableDefaultApplied =
            try c.decodeIfPresent(Bool.self, forKey: .durableDefaultApplied) ?? true
        peekCollapsedProjects =
            try c.decodeIfPresent(Bool.self, forKey: .peekCollapsedProjects) ?? true
        // An unknown raw value (a newer build's option) falls back, not the decode.
        doneExpiry = (try? c.decodeIfPresent(DoneExpiry.self, forKey: .doneExpiry)) ?? .default
        sidebarDetails =
            try c.decodeIfPresent(SidebarDetails.self, forKey: .sidebarDetails) ?? SidebarDetails()
        tagList = try c.decodeIfPresent([String].self, forKey: .tagList).map(TagList.sanitized)
            ?? TagList.defaults
        // A word a newer build wrote must not cost the whole workspace.
        searchShortcut = (try? c.decodeIfPresent(SearchShortcut.self, forKey: .searchShortcut)) ?? .default
        shortcuts = (try? c.decodeIfPresent(ShortcutBook.self, forKey: .shortcuts)) ?? ShortcutBook()
        defaultIDEBundleID = try c.decodeIfPresent(String.self, forKey: .defaultIDEBundleID)
        askedAboutSpaceSwitching =
            try c.decodeIfPresent(Bool.self, forKey: .askedAboutSpaceSwitching) ?? false
        // No key = a state from before this existed = somebody who already uses the app.
        onboarding = (try? c.decodeIfPresent(OnboardingState.self, forKey: .onboarding)) ?? OnboardingState()
        // The version that last wrote this file decides whether a stored prompt source was a choice.
        sidebarDetails = sidebarDetails.migrated(lastLaunchedVersion: onboarding.lastLaunchedVersion)
        tabLayout = (try? c.decodeIfPresent(TabLayout.self, forKey: .tabLayout)) ?? TabLayout()
        projectColor = (try? c.decodeIfPresent(ProjectColorLook.self, forKey: .projectColor)) ?? ProjectColorLook()
        backgroundCountsAsRunning = (try? c.decodeIfPresent(Bool.self, forKey: .backgroundCountsAsRunning)) ?? true
        notepad = (try? c.decodeIfPresent(NotepadLook.self, forKey: .notepad)) ?? NotepadLook()
        // GitHub is the truth for what is requested: a record a newer build wrote
        // costs the review list, never the workspace.
        reviews = (try? c.decodeIfPresent([String: ReviewRecord].self, forKey: .reviews)) ?? [:]
        reviewsEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .reviewsEnabled)) ?? false
        // The user's own list: a board a newer build wrote loses the cards it cannot read, not all.
        todos = (try? c.decodeIfPresent(TodoBoard.self, forKey: .todos)) ?? TodoBoard()
        todosEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .todosEnabled)) ?? false
        devServerLinksEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .devServerLinksEnabled)) ?? true
        todoAutoDone = (try? c.decodeIfPresent(TodoAutoDone.self, forKey: .todoAutoDone)) ?? .never
        todoistFilter = (try? c.decodeIfPresent(String.self, forKey: .todoistFilter)) ?? ""
        claudeSleep = (try? c.decodeIfPresent(ClaudeSleep.self, forKey: .claudeSleep)) ?? .off
        jiraEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .jiraEnabled)) ?? false
        jira = (try? c.decodeIfPresent(JiraLook.self, forKey: .jira)) ?? JiraLook()
    }
}
