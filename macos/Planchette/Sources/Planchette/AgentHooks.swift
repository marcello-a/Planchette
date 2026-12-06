import Foundation

/// The hook events of every agent, in Claude Code's words.
///
/// The app's state rules (`AttentionState.forHookEvent`, `questionStands`) speak Claude
/// Code's vocabulary: `UserPromptSubmit`, `Notification` with a `notification_type`,
/// `Stop`, `session_id`, `agent_id` for a subagent. Each agent names the same moments its
/// own way — Gemini CLI's turn ends with `AfterAgent`, Cursor's with `stop`, Cline's with
/// `agent_end` — so the event is translated here, once, before anything reads it. Pure and
/// table-tested (`AgentHooksTests`): the payloads come from each agent's source.
///
/// Two agents run hooks they were never given: Cursor CLI and Grok Build also read
/// `~/.claude/settings.json`, so Planchette's Claude hook fires inside them with the label
/// `claude`. `identify` recognizes them by their payload and gives the terminal its real
/// agent; without that, a Cursor terminal was a Claude terminal, resumed with
/// `claude --resume`.
enum AgentHooks {
    /// The agent that really sent `event`, given the label its hook command carries.
    static func identify(label: AgentKind, event: [String: Any]) -> AgentKind {
        guard label == .claude else { return label }
        // Gemini CLI's own event names: `gemini hooks migrate` copies the Claude hooks.
        let name = event["hook_event_name"] as? String ?? ""
        if ["BeforeAgent", "AfterAgent", "BeforeTool", "AfterTool"].contains(name) { return .gemini }
        // Every Cursor payload carries its version; no Claude Code payload does.
        if event["cursor_version"] != nil { return .cursor }
        // Grok Build sends its own camelCase keys next to Claude's.
        if event["hookEventName"] != nil || event["sessionId"] != nil { return .grok }
        return .claude
    }

    /// Grok Build runs the Claude hooks *and* the file Planchette gives it, so each of its
    /// events comes twice; the Claude copy lacks `StopCancelled`, so it is the one dropped.
    static func isClaudeHookCopy(label: AgentKind, agent: AgentKind) -> Bool {
        label == .claude && agent == .grok
    }

    /// An event that changes no state (`normalize` said nil): it still proves the agent
    /// alive, and carries nothing of Claude's — not even another agent's transcript.
    static func ignored(_ agent: AgentKind, _ event: [String: Any]) -> [String: Any] {
        var out = event
        out["hook_event_name"] = ""
        if agent != .claude { out["transcript_path"] = nil }
        return out
    }

    /// `event` with Claude Code's event name, session id, notification type and subagent
    /// marker, or nil when the event means nothing for the terminal's state and should
    /// change nothing (it still proves the agent alive — see `HookServer`).
    static func normalize(_ agent: AgentKind, _ event: [String: Any]) -> [String: Any]? {
        var out = event
        // The transcript belongs to Claude Code: titles, context and resume read it as one.
        if agent != .claude { out["transcript_path"] = nil }
        let name = event["hook_event_name"] as? String ?? event["event"] as? String ?? ""
        let sessionID = event["session_id"] as? String ?? event["sessionId"] as? String
            ?? event["conversation_id"] as? String
        if let sessionID { out["session_id"] = sessionID }
        if agent != .claude {
            // The PR pill knows Claude Code's tools (`PullRequests.toolMayChangeGit`); a
            // question is matched to its tool by name, so the name a notification's text
            // gives is mapped the same way where it is read (`AppState.applyHookEvent`).
            if let tool = event["tool_name"] as? String { out["tool_name"] = canonicalTool(tool) }
        }

        func renamed(_ claudeName: String?) -> [String: Any]? {
            guard let claudeName else { return nil }
            out["hook_event_name"] = claudeName
            return out
        }
        /// A notification that asks the user something, in Claude Code's type.
        func asking() -> [String: Any]? {
            out["notification_type"] = "permission_prompt"
            return renamed("Notification")
        }

        switch agent {
        case .claude, .codex, .none:
            return out

        case .droid:
            // Claude Code's names. An Esc sends no `Stop`: an `idle_prompt` notice comes in
            // its place (a failed turn sends a plain `Stop`).
            if name == "Notification", event["notification_type"] as? String == "idle_prompt" {
                return renamed("TurnCancelled")
            }
            return out

        case .qwen:
            // Claude Code's names. `idle_prompt` fires each time the UI goes idle — at
            // start-up too — so it is no question; `isQuestion` already says so.
            return out

        case .gemini:
            switch name {
            case "BeforeAgent": return renamed("UserPromptSubmit")
            case "AfterAgent": return renamed("Stop")
            case "BeforeTool": return renamed("PreToolUse")
            case "AfterTool": return renamed("PostToolUse")
            // The only type is `ToolPermission`: a tool, `ask_user` or the plan's exit
            // waits for a yes.
            case "Notification": return asking()
            case "SessionStart", "SessionEnd": return renamed(name)
            default: return nil
            }

        case .copilot:
            // Planchette installs the PascalCase events, which carry Claude's payload;
            // only `notification` has one schema (camelCase `sessionId`).
            switch name {
            case "Notification", "notification":
                let type = event["notification_type"] as? String
                guard type == "permission_prompt" || type == "elicitation_dialog" else { return nil }
                return asking()
            case "ErrorOccurred", "errorOccurred":
                // A recoverable error is retried within the turn. The text is in `error.message`.
                if (event["recoverable"] as? Bool) == true { return nil }
                if let error = event["error"] as? [String: Any] { out["error"] = error["message"] as? String }
                return renamed("StopFailure")
            case "agentStop": return renamed("Stop")
            case "userPromptSubmitted": return renamed("UserPromptSubmit")
            default: return renamed(name)
            }

        case .cursor:
            switch name {
            case "beforeSubmitPrompt": return renamed("UserPromptSubmit")
            case "preToolUse", "beforeShellExecution", "beforeMCPExecution": return renamed("PreToolUse")
            case "postToolUse", "postToolUseFailure", "afterShellExecution", "afterMCPExecution":
                return renamed("PostToolUse")
            case "stop":
                switch event["status"] as? String {
                case "error": return renamed("StopFailure")
                case "aborted": return renamed("TurnCancelled")
                default: return renamed("Stop")
                }
            case "subagentStop": return renamed("SubagentStop")
            case "sessionStart": return renamed("SessionStart")
            case "sessionEnd": return renamed("SessionEnd")
            default: return nil
            }

        case .grok:
            if event["subagentType"] != nil { out["agent_id"] = event["subagentType"] }
            if let type = event["notificationType"] as? String { out["notification_type"] = type }
            // Grok sends one more `Stop` as the session ends; `SessionEnd` follows it and
            // frees the terminal, so it is passed on rather than filtered by a field whose
            // values are not documented.
            switch name {
            case "StopCancelled": return renamed("TurnCancelled")
            default: return renamed(name)
            }

        case .vibe:
            // The hook type, spelled `pre_agent` or `PreAgent`: Vibe's docs name the types,
            // not the value of `hook_event_name`.
            switch name.lowercased().replacingOccurrences(of: "_", with: "") {
            case "preagent": return renamed("UserPromptSubmit")
            case "pretool": return renamed("PreToolUse")
            case "sessionstart": return renamed("SessionStart")
            case "sessionend": return renamed("SessionEnd")
            case "notification":
                switch event["notification_type"] as? String {
                case "approval_requested", "question_asked": return asking()
                case "turn_completed": return renamed("Stop")
                case "turn_failed": return renamed("StopFailure")
                default: return nil
                }
            default: return nil
            }

        case .kimi:
            switch name {
            // The answer to a permission: the turn goes on, and the question is over.
            case "PermissionResult": return renamed("PreToolUse")
            case "Interrupt": return renamed("TurnCancelled")
            case "TurnStarted", "SessionHeartbeat", "Notification": return nil
            default: return renamed(name)
            }

        case .auggie:
            if out["message"] == nil, let text = event["notification_message"] as? String {
                out["message"] = text
            }
            switch name {
            case "PromptSubmit": return renamed("UserPromptSubmit")
            // Every end of a turn is a `Stop`; its cause tells an Esc and a failure apart.
            case "Stop":
                switch event["agent_stop_cause"] as? String {
                case "interrupted": return renamed("TurnCancelled")
                case "error": return renamed("StopFailure")
                default: return renamed("Stop")
                }
            default: return renamed(name)
            }

        case .cline:
            // Every Cline payload names its agent; a subagent also names its parent.
            let parent = event["parent_agent_id"] as? String ?? ""
            out["agent_id"] = parent.isEmpty ? nil : event["agent_id"]
            // `taskId` names the conversation; `cline --id` takes the root session's id.
            out["session_id"] = (event["sessionContext"] as? [String: Any])?["rootSessionId"] as? String
            if let prompt = (event["userPromptSubmit"] as? [String: Any])?["prompt"] as? String { out["prompt"] = prompt }
            if let error = event["error"] as? [String: Any] { out["error"] = error["message"] as? String }
            switch event["hookName"] as? String ?? name {
            case "agent_start", "agent_resume", "prompt_submit": return renamed("UserPromptSubmit")
            case "agent_end": return renamed("Stop")
            case "agent_error": return renamed("StopFailure")
            case "agent_abort": return renamed("TurnCancelled")
            case "session_shutdown": return renamed("SessionEnd")
            default: return nil
            }
        }
    }

    // MARK: Tool names

    /// The other agents' tools under Claude Code's names, where one does the same thing: a
    /// shell is `Bash` (its `command` is read the same way), a read, an edit or a search is
    /// one of the tools that leave git alone. Anything else keeps its name.
    static func canonicalTool(_ name: String) -> String {
        switch name.lowercased() {
        case "run_shell_command", "shell", "bash", "execute", "execute_command", "run_command",
             "exec_command", "run_terminal_cmd", "terminal":
            return "Bash"
        case "read", "read_file", "read_many_files", "readfile", "readmanyfiles", "view", "cat":
            return "Read"
        case "write", "create", "write_file", "writefile", "create_file", "write_to_file", "save-file":
            return "Write"
        case "replace", "edit", "edit_file", "editfile", "str_replace", "strreplacefile", "apply_patch",
             "applypatch", "replace_in_file", "multiedit", "multi_edit":
            return "Edit"
        case "grep", "search_file_content", "ripgrep", "search", "search_files", "grep_search":
            return "Grep"
        case "glob", "find", "find_files", "file_search":
            return "Glob"
        case "list_directory", "ls", "list_files", "list_dir":
            return "LS"
        case "web_fetch", "fetch", "webfetch", "fetchurl":
            return "WebFetch"
        case "google_web_search", "web_search", "websearch", "searchweb":
            return "WebSearch"
        default:
            return name
        }
    }
}
