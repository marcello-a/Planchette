import Foundation

/// The hooks of the agents beyond Claude Code and Codex, wired up the same way: only when
/// the agent's own folder exists (never created), every foreign setting and hook kept, run
/// on every launch and idempotent. What each hook sends is turned into Claude Code's words
/// by `AgentHooks`.
///
/// Where a format allows it, Planchette writes a file of its own (Grok, Copilot, Cline)
/// instead of editing the user's config. JSON configs in Claude Code's shape get the same
/// merge as `~/.claude/settings.json`; TOML configs get one marked block that Planchette
/// keeps current, edited as text so the user's comments and order stay.
///
/// Cursor CLI is not here on purpose: it already runs the Claude hooks from
/// `~/.claude/settings.json` (`AgentHooks.identify`), and a second hook of its own would
/// report every event twice. Grok Build runs them too, but they lack its `StopCancelled`
/// (a turn stopped with Esc): it gets its own file, and its copy of the Claude hooks is
/// dropped (`AgentHooks.isClaudeHookCopy`).
extension HookInstaller {
    /// One agent's hook config.
    struct AgentHookTarget {
        let agent: AgentKind
        /// The folder that says the agent is installed. Never created.
        let home: URL
        /// Writes the hooks under `home`, given the hook command.
        let install: (_ home: URL, _ hookCmd: String) throws -> Void
    }

    // The events per agent: a turn's start, its question, its end and failure, the
    // session's start and end. Nothing that fires per streamed chunk or per heartbeat.

    /// Qwen Code copied Claude Code's names (`~/.qwen/settings.json`).
    static let qwenEvents = [
        "SessionStart", "UserPromptSubmit", "Notification", "PermissionRequest",
        "PreToolUse", "PostToolUse", "PostToolUseFailure", "PermissionDenied",
        "Stop", "StopFailure", "SessionEnd",
    ]
    /// Gemini CLI (`~/.gemini/settings.json`). `AfterModel` fires per streamed chunk.
    static let geminiEvents = [
        "SessionStart", "SessionEnd", "BeforeAgent", "AfterAgent", "BeforeTool", "AfterTool", "Notification",
    ]
    /// Factory Droid (`~/.factory/settings.json`), Claude Code's names.
    static let droidEvents = [
        "SessionStart", "UserPromptSubmit", "Notification", "PreToolUse", "PostToolUse", "Stop", "SessionEnd",
    ]
    /// Augment's Auggie (`~/.augment/settings.json`): `PromptSubmit`, not `UserPromptSubmit`.
    static let auggieEvents = [
        "SessionStart", "PromptSubmit", "Notification", "PreToolUse", "PostToolUse", "Stop", "SessionEnd",
    ]
    /// Grok Build (`~/.grok/hooks/planchette.json`).
    static let grokEvents = [
        "SessionStart", "UserPromptSubmit", "Notification", "PreToolUse", "PostToolUse",
        "PostToolUseFailure", "PermissionDenied", "Stop", "StopFailure", "StopCancelled", "SessionEnd",
    ]
    /// Copilot CLI (`~/.copilot/hooks/planchette.json`). A PascalCase event gets Claude
    /// Code's payload; `notification` (permission prompts) exists only in camelCase.
    static let copilotEvents = [
        "SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "Stop", "ErrorOccurred",
        "SessionEnd", "notification",
    ]
    /// Mistral Vibe (`~/.vibe/hooks.toml`): hook types, not event names. The question, the
    /// end of a turn and its failure are `notification`s.
    static let vibeHookTypes = ["session_start", "session_end", "pre_agent", "pre_tool", "notification"]
    /// Kimi Code (`~/.kimi-code/config.toml`).
    static let kimiEvents = [
        "SessionStart", "SessionEnd", "UserPromptSubmit", "PermissionRequest", "PermissionResult",
        "Stop", "StopFailure", "Interrupt",
    ]
    /// Cline (`~/.cline/hooks/<name>`, one executable per event). Not the tool events:
    /// they block the tool call, and what Cline makes of a silent hook there is unknown.
    static let clineHooks = [
        "TaskStart", "TaskResume", "UserPromptSubmit", "TaskComplete", "TaskError", "TaskCancel",
        "SessionShutdown",
    ]

    static func otherAgentTargets(home: URL) -> [AgentHookTarget] {
        func dir(_ path: String) -> URL { home.appendingPathComponent(path, isDirectory: true) }
        return [
            AgentHookTarget(agent: .qwen, home: dir(".qwen")) { home, cmd in
                try mergeNestedHooks(
                    at: home.appendingPathComponent("settings.json"), events: qwenEvents, hookCmd: cmd,
                    unparseable: "hook-install.qwen_settings_unparseable")
            },
            AgentHookTarget(agent: .gemini, home: dir(".gemini")) { home, cmd in
                // `timeout` in milliseconds. A hook entry without a name shows as its command.
                try mergeNestedHooks(
                    at: home.appendingPathComponent("settings.json"), events: geminiEvents, hookCmd: cmd,
                    hookFields: ["name": "planchette", "timeout": 5000],
                    unparseable: "hook-install.gemini_settings_unparseable")
            },
            AgentHookTarget(agent: .droid, home: dir(".factory")) { home, cmd in
                try mergeNestedHooks(
                    at: home.appendingPathComponent("settings.json"), events: droidEvents, hookCmd: cmd,
                    unparseable: "hook-install.droid_settings_unparseable")
            },
            AgentHookTarget(agent: .auggie, home: dir(".augment")) { home, cmd in
                try mergeNestedHooks(
                    at: home.appendingPathComponent("settings.json"), events: auggieEvents, hookCmd: cmd,
                    unparseable: "hook-install.auggie_settings_unparseable")
            },
            AgentHookTarget(agent: .grok, home: dir(".grok")) { home, cmd in
                try mergeNestedHooks(
                    at: home.appendingPathComponent("hooks/planchette.json"), events: grokEvents, hookCmd: cmd,
                    hookFields: ["timeout": 5],
                    unparseable: "hook-install.grok_hooks_unparseable")
            },
            AgentHookTarget(agent: .copilot, home: dir(".copilot")) { home, cmd in
                try writeIfChanged(copilotHooks(hookCmd: cmd), to: home.appendingPathComponent("hooks/planchette.json"))
            },
            AgentHookTarget(agent: .vibe, home: dir(".vibe")) { home, cmd in
                try writeManagedTOMLBlock(vibeHooksBlock(hookCmd: cmd), to: home.appendingPathComponent("hooks.toml"))
            },
            AgentHookTarget(agent: .kimi, home: dir(".kimi-code")) { home, cmd in
                try writeManagedTOMLBlock(kimiHooksBlock(hookCmd: cmd), to: home.appendingPathComponent("config.toml"))
            },
            AgentHookTarget(agent: .cline, home: dir(".cline")) { home, cmd in
                try writeClineHooks(in: home.appendingPathComponent("hooks", isDirectory: true), hookCmd: cmd)
            },
        ]
    }

    /// Wire up every installed agent of `otherAgentTargets`. One agent's broken config
    /// must not stop the others.
    static func installOtherAgents(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: hookScriptURL.path) else { return }
        for target in otherAgentTargets(home: home) where fm.fileExists(atPath: target.home.path) {
            do {
                try target.install(target.home, hookCommand(for: target.agent))
            } catch {
                Log.error("hook-install.agent_write_failed", describeWriteFailure(error, path: target.home.path))
            }
        }
    }

    // MARK: Copilot CLI — a hooks file of its own

    /// Pure: the whole of `~/.copilot/hooks/planchette.json`.
    static func copilotHooks(hookCmd: String) -> Data {
        var hooks: [String: Any] = [:]
        for event in copilotEvents {
            hooks[event] = [["type": "command", "bash": hookCmd, "timeoutSec": 10]]
        }
        let root: [String: Any] = ["version": 1, "hooks": hooks]
        return (try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    }

    static func writeIfChanged(_ data: Data, to url: URL) throws {
        if (try? Data(contentsOf: url)) == data { return }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: realLocation(of: url), options: .atomic)
        Log.info("hook install: wired Planchette hooks into \(url.path)")
    }

    // MARK: TOML configs — one block Planchette keeps current

    static let tomlBlockStart = "# >>> Planchette hooks (kept current by Planchette)"
    static let tomlBlockEnd = "# <<< Planchette hooks"

    /// A TOML basic string.
    private static func tomlString(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// Pure: Mistral Vibe's hooks, one `[[hooks]]` per type.
    static func vibeHooksBlock(hookCmd: String) -> String {
        vibeHookTypes.map {
            "[[hooks]]\nname = \(tomlString("planchette-\($0)"))\ntype = \(tomlString($0))\n"
                + "command = \(tomlString(hookCmd))\ntimeout = 10\n"
        }.joined(separator: "\n")
    }

    /// Pure: Kimi Code's hooks, one `[[hooks]]` per event.
    static func kimiHooksBlock(hookCmd: String) -> String {
        kimiEvents.map {
            "[[hooks]]\nevent = \(tomlString($0))\ncommand = \(tomlString(hookCmd))\ntimeout = 10\n"
        }.joined(separator: "\n")
    }

    /// Pure: `content` with Planchette's block replaced, or appended at the end; nil when
    /// nothing changes, or when the file cannot safely take Planchette's `[[hooks]]`:
    /// - `hooks` is something else there — a table (`[hooks]`, `[hooks.x]`), a top-level
    ///   key (`hooks = [...]`, `"hooks" = …`, `hooks.x = …`) — which an array of tables
    ///   would contradict, and the agent would not start;
    /// - the file runs `planchette-hook` outside the markers: they were lost (a tool that
    ///   rewrote the file without comments), and a second block would fire every hook twice.
    /// Lines are compared without `\r` and outer blanks, so a file turned CRLF still matches.
    static func tomlWithManagedBlock(_ content: String, block: String) -> String? {
        let wrapped = "\(tomlBlockStart)\n\(block)\(tomlBlockEnd)\n"
        var lines = content.components(separatedBy: "\n")
        let trimmed = lines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let start = trimmed.firstIndex(of: tomlBlockStart),
           let end = trimmed[start...].firstIndex(of: tomlBlockEnd) {
            let current = trimmed[start...end].joined(separator: "\n") + "\n"
            if current == wrapped { return nil }
            lines.replaceSubrange(start...end, with: wrapped.dropLast().components(separatedBy: "\n"))
            return lines.joined(separator: "\n")
        }
        if content.contains("planchette-hook") { return nil }
        var topLevel = true
        for line in trimmed where !line.hasPrefix("#") {
            if line.hasPrefix("[[") {
                topLevel = false
                let name = line.dropFirst(2).prefix { $0 != "]" }.trimmingCharacters(in: .whitespaces)
                if name.hasPrefix("hooks.") { return nil }
            } else if line.hasPrefix("[") {
                topLevel = false
                let name = line.dropFirst().prefix { $0 != "]" }.trimmingCharacters(in: .whitespaces)
                if name == "hooks" || name.hasPrefix("hooks.") { return nil }
            } else if topLevel, let key = line.split(separator: "=", maxSplits: 1).first {
                let bare = key.trimmingCharacters(in: .whitespaces)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                if bare == "hooks" || bare.hasPrefix("hooks.") || bare.hasPrefix("hooks\".")
                    || bare.hasPrefix("hooks'.") { return nil }
            }
        }
        let base = content.isEmpty || content.hasSuffix("\n") ? content : content + "\n"
        return base + (base.isEmpty ? "" : "\n") + wrapped
    }

    static func writeManagedTOMLBlock(_ block: String, to url: URL) throws {
        // A file that exists but is not readable text is the user's whole config.
        guard let existing = readTextIfPresent(url) else {
            Log.error("hook-install.agent_config_unreadable", "hook install: \(url.path) unreadable — skipping")
            return
        }
        guard let updated = tomlWithManagedBlock(existing, block: block) else { return }
        if !existing.isEmpty {
            backUpOnce(url, as: url.deletingPathExtension().appendingPathExtension("toml.planchette-bak"))
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try updated.write(to: realLocation(of: url), atomically: true, encoding: .utf8)
        Log.info("hook install: wired Planchette hooks into \(url.path)")
    }

    // MARK: Cline — one executable per event

    static let clineMarker = "# Planchette: forwards this Cline hook to the app"

    /// Pure: the script for one Cline hook.
    static func clineHookScript(hookCmd: String) -> String {
        "#!/bin/sh\n\(clineMarker) (kept current by Planchette).\nexec \(hookCmd)\n"
    }

    /// Writes Planchette's hook files; a file of the user's own under the same name stays.
    static func writeClineHooks(in dir: URL, hookCmd: String) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let script = clineHookScript(hookCmd: hookCmd)
        for name in clineHooks {
            let url = dir.appendingPathComponent(name)
            // Anything already there — a script, a binary, a link, even a dangling one — is
            // the user's, unless it is Planchette's own script.
            if (try? fm.attributesOfItem(atPath: url.path)) != nil {
                guard let existing = try? String(contentsOf: url, encoding: .utf8),
                      existing.contains(clineMarker), existing != script else { continue }
            }
            let target = realLocation(of: url)
            try script.write(to: target, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: target.path)
        }
    }
}
