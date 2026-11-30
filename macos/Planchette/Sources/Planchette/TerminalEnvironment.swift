import Foundation

/// What every Planchette terminal is handed in its environment. Pure; shared with Linux.
extension GhosttySurfaceNSView {
    /// The identity every Planchette terminal carries into its processes.
    ///
    /// Shared with `Durable`: a tmux pane does **not** inherit these from the
    /// client that created its session. tmux starts one server for all sessions,
    /// the server keeps the environment of whichever client started it, and
    /// `update-environment` only refreshes a fixed list that ours are not on — so
    /// without passing them per session (`new-session -e`), every durable
    /// terminal would report as the *first* one: its hook events, its task line,
    /// its notifications and the CLI's "this terminal" default.
    static func planchetteEnvironment(sessionID: UUID) -> [(key: String, value: String)] {
        [
            ("PLANCHETTE_SESSION", sessionID.uuidString),
            ("PLANCHETTE_SOCKET", HookServer.socketPath),
            // Notification tools (e.g. peon-ping/OpenPeon) run this on click so
            // the right terminal comes to front via our hook socket. Resolves the
            // socket at click time, not at terminal creation: in a durable
            // terminal this outlives the app instance that set it, so a stale
            // path must fall back to the pointer. A failed send — not a missing
            // file — is the signal to move on, because a killed instance leaves
            // its socket file behind.
            ("PEON_CLICK_COMMAND",
             clickCommand(
                sessionID: sessionID, socketPath: HookServer.socketPath,
                pointerPath: HookServer.socketPointerURL.path)),
            // So an agent in this terminal can drive Planchette (see skills/planchette).
            ("PLANCHETTE_CLI", HookInstaller.cliURL.path),
        ]
    }

    /// The shell line a notification tool runs when its banner is clicked: it
    /// tells the app to bring this terminal to the front.
    ///
    /// Both paths are single-quoted. They come from the user's home (or from
    /// `PLANCHETTE_STATE_DIR`), and a path with a space in it split the unquoted
    /// `cat` into two arguments, so the click silently did nothing. The socket must
    /// be a real socket (not a symlink) this user owns before an event is sent to it
    /// — the same rule as the hook script, for the same reason: the default path is
    /// in /tmp.
    static func clickCommand(sessionID: UUID, socketPath: String, pointerPath: String) -> String {
        "E='{\"planchette_session\":\"\(sessionID.uuidString)\","
            + "\"event\":{\"hook_event_name\":\"PlanchetteFocus\"}}';"
            + " for T in \(Durable.singleQuoted(socketPath))"
            + " \"$(cat \(Durable.singleQuoted(pointerPath)) 2>/dev/null)\";"
            + " do [ ! -L \"$T\" ] && [ -S \"$T\" ] && [ -O \"$T\" ] || continue;"
            + " printf '%s' \"$E\" | nc -U \"$T\" >/dev/null 2>&1 && break; done"
    }
}
