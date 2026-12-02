import CGtk
import Foundation

/// The shared sources name the terminal view after the macOS class.
typealias GhosttySurfaceNSView = TerminalView

/// One PTY-backed terminal: a VTE widget, kept alive by `TerminalRegistry`
/// while the GTK layout comes and goes. Reports title, folder and exit to
/// `AppState` through the same notifications as the macOS surface.
@MainActor
final class TerminalView {
    let sessionID: UUID
    let widget: Widget
    private let workingDirectory: String
    private let initialInput: String?
    private let command: String?

    var onFocus: (() -> Void)?
    var isActive: (() -> Bool)?
    var hasLiveClaude: (() -> Bool)?
    var isDurableTerminal = false
    /// The window the terminal is in, set by the GTK window that shows it.
    var window: NSWindow?

    private(set) var childPID: pid_t = 0
    private var spawned = false
    private var closed = false
    private var lastPwd: String?

    private var vte: UnsafeMutablePointer<VteTerminal> { cast(raw(widget)) }

    init(sessionID: UUID, workingDirectory: String, initialInput: String?, command: String?) {
        self.sessionID = sessionID
        self.workingDirectory = workingDirectory
        self.initialInput = initialInput
        self.command = command
        let w = vte_terminal_new()!
        widget = w
        // Owned here, not by whichever container shows it right now.
        g_object_ref_sink(raw(w))
        expand(w, h: true, v: true)
        configure()
        connectSignals()
    }

    private func configure() {
        vte_terminal_set_scrollback_lines(vte, 10_000)
        vte_terminal_set_mouse_autohide(vte, 1)
        vte_terminal_set_allow_hyperlink(vte, 1)
        vte_terminal_set_bold_is_bright(vte, 1)
        let font = pango_font_description_from_string("Monospace 11")
        vte_terminal_set_font(vte, font)
        pango_font_description_free(font)
        // ⌘-click on macOS, Ctrl-click here: a printed `path:line` opens in the IDE.
        let regex = vte_regex_new_for_match(FileLinkPattern.pcre, -1, UInt32(PCRE2_MULTILINE_FLAG), nil)
        if let regex {
            let tag = vte_terminal_match_add_regex(vte, regex, 0)
            vte_terminal_match_set_cursor_name(vte, tag, "pointer")
            vte_regex_unref(regex)
        }
    }

    private func connectSignals() {
        let id = sessionID
        onInt(raw(widget), "child-exited") { [weak self] status in
            guard let self, !self.closed else { return }
            // A durable terminal's client (tmux) leaving is not the session ending.
            let name: Notification.Name = self.isDurableTerminal ? .planchetteSurfaceProcessExited : .planchetteSurfaceChildExited
            NotificationCenter.default.post(name: name, object: nil, userInfo: ["sessionID": id, "exitCode": Int(status)])
        }
        on(raw(widget), "window-title-changed") { [weak self] in
            guard let self, let title = vte_terminal_get_window_title(self.vte) else { return }
            NotificationCenter.default.post(
                name: .planchetteSurfaceTitle, object: nil,
                userInfo: ["sessionID": id, "title": String(cString: title)])
        }
        on(raw(widget), "current-directory-uri-changed") { [weak self] in
            guard let self, let uri = vte_terminal_get_current_directory_uri(self.vte),
                  let path = URL(string: String(cString: uri))?.path
            else { return }
            self.reportsOSC7 = true
            self.reportPwd(path)
        }
        let focus = gtk_event_controller_focus_new()!
        on(raw(focus), "enter") { [weak self] in self?.onFocus?() }
        gtk_widget_add_controller(widget, focus)

        // Ctrl-click on a file link.
        let click = gtk_gesture_click_new()!
        gtk_gesture_single_set_button(click, 1)
        gtk_event_controller_set_propagation_phase(click, GTK_PHASE_CAPTURE)
        onPressed(raw(click)) { [weak self] _, x, y in
            guard let self else { return }
            let state = gtk_event_controller_get_current_event_state(click)
            guard state.rawValue & GDK_CONTROL_MASK.rawValue != 0 else { return }
            var tag: Int32 = 0
            guard let match = takeString(vte_terminal_check_match_at(self.vte, x, y, &tag)) else { return }
            gtk_gesture_set_state(click, GTK_EVENT_SEQUENCE_CLAIMED)
            NotificationCenter.default.post(name: .planchetteOpenFileLink, object: nil,
                                            userInfo: ["sessionID": id, "link": match])
        }
        gtk_widget_add_controller(widget, click)
    }

    /// The folder from OSC 7, or (shells that send none) from `/proc/<pid>/cwd`.
    fileprivate func reportPwd(_ path: String) {
        guard path != lastPwd else { return }
        lastPwd = path
        NotificationCenter.default.post(name: .planchetteSurfacePwd, object: nil,
                                        userInfo: ["sessionID": sessionID, "pwd": path])
    }

    func pollWorkingDirectory() {
        guard childPID > 0, !reportsOSC7, let shell = shellPID(), let cwd = ProcFS.workingDirectory(of: shell) else { return }
        reportPwd(cwd)
    }

    /// The shell whose folder the terminal shows: the child itself, or for a durable
    /// terminal the pane's shell inside the tmux server. tmux is asked once, off the
    /// main thread (a pane keeps its shell); until it answers there is no folder to read.
    private func shellPID() -> pid_t? {
        guard isDurableTerminal else { return childPID }
        if let panePID { return panePID }
        guard !askingTmux, let tmux = Durable.tmuxPath() else { return nil }
        askingTmux = true
        let target = Durable.paneTarget(for: sessionID)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = Subprocess.run(tmux, ["-L", Durable.serverName, "display-message", "-p", "-t", target, "#{pane_pid}"], timeout: 5)
            let pid = result.flatMap { $0.timedOut ? nil : pid_t($0.stdoutString.trimmingCharacters(in: .whitespacesAndNewlines)) }
            DispatchQueue.main.async {
                self?.askingTmux = false
                self?.panePID = pid
            }
        }
        return nil
    }

    private var askingTmux = false
    private var panePID: pid_t?

    /// True once the shell sent OSC 7: from then on it reports its folder itself.
    private var reportsOSC7 = false

    // MARK: Spawning

    /// Starts the shell (or the durable terminal's tmux) once. True when it runs.
    @discardableResult
    func createSurface() -> Bool {
        if spawned { return !closed }
        spawned = true
        let env = ProcessInfo.processInfo.environment
        let shell = env["SHELL"].flatMap { $0.isEmpty ? nil : $0 } ?? "/bin/bash"
        let argv: [String] = command.map { ["/bin/sh", "-c", "exec " + $0] } ?? [shell, "-l"]
        var environment = env
        for (key, value) in GhosttySurfaceNSView.planchetteEnvironment(sessionID: sessionID) {
            environment[key] = value
        }
        environment["TERM_PROGRAM"] = "Planchette"
        environment["COLORTERM"] = "truecolor"
        let envp = environment.map { "\($0.key)=\($0.value)" }

        let cwd = FileManager.default.fileExists(atPath: workingDirectory) ? workingDirectory : NSHomeDirectory()
        let context = Unmanaged.passRetained(self).toOpaque()
        withCStrings(argv) { argvC in
            withCStrings(envp) { envC in
                vte_terminal_spawn_async(
                    vte, VTE_PTY_DEFAULT, cwd, argvC, envC, G_SPAWN_SEARCH_PATH,
                    nil, nil, nil, -1, nil,
                    { terminal, pid, error, data in
                        let view = Unmanaged<TerminalView>.fromOpaque(data!).takeRetainedValue()
                        MainActor.assumeIsolated { view.spawned(pid: pid, error: error) }
                    },
                    context)
            }
        }
        return true
    }

    private func spawned(pid: pid_t, error: UnsafeMutablePointer<GError>?) {
        Log.debug("terminal: spawned pid \(pid) for \(sessionID)")
        if let error {
            Log.error("terminal.spawn_failed", "terminal: spawn failed: \(String(cString: error.pointee.message))")
            closed = true
            return
        }
        // Closed before the shell came up: the widget is gone, and so must the shell be.
        guard !closed else {
            if pid > 0 { kill(pid, SIGHUP) }
            return
        }
        childPID = pid
        if let input = initialInput, !input.isEmpty { sendRaw(input) }
    }

    func destroySurface() {
        closed = true
        if childPID > 0 { kill(childPID, SIGHUP) }
        childPID = 0
    }

    func updateSize(_ size: CGSize) {}

    // MARK: Input

    /// Typed as a paste (bracketed when the program asked for it), as on macOS.
    func sendText(_ text: String) {
        vte_terminal_paste_text(vte, text)
    }

    func pressReturn() { sendRaw("\r") }

    func sendRaw(_ text: String) {
        var bytes = Array(text.utf8CString.dropLast())
        vte_terminal_feed_child(vte, &bytes, bytes.count)
    }

    func focus() { gtk_widget_grab_focus(widget) }

    // MARK: Reading

    /// The visible screen as text — what `ScreenDetection` reads.
    func readViewport() -> String? {
        guard spawned, !closed else { return nil }
        return takeString(vte_terminal_get_text_format(vte, VTE_FORMAT_TEXT)).map(Self.trimmingBlankTail)
    }

    /// VTE returns every row of the screen, the empty ones below the prompt too;
    /// libghostty's text ends at the last written row. `session.read` takes the last
    /// lines, so the empty rows would hide everything.
    static func trimmingBlankTail(_ text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty, lines.count > 1 { lines.removeLast() }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The scrollback and screen as plain text, cut to about the last `lastBytes` bytes.
    func readScrollback(lastBytes: Int = 800_000) -> String? {
        guard spawned, !closed else { return nil }
        guard let stream = g_memory_output_stream_new_resizable() else { return nil }
        defer { g_object_unref(raw(stream)) }
        guard vte_terminal_write_contents_sync(vte, cast(raw(stream)), VTE_WRITE_DEFAULT, nil, nil) != 0 else { return nil }
        let size = Int(g_memory_output_stream_get_data_size(cast(raw(stream))))
        guard size > 0, let data = g_memory_output_stream_get_data(cast(raw(stream))) else { return "" }
        let offset = max(0, size - lastBytes)
        let bytes = UnsafeRawBufferPointer(start: data.advanced(by: offset), count: size - offset)
        return Self.trimmingBlankTail(String(decoding: bytes, as: UTF8.self))
    }

    // MARK: Search

    private var searchNeedle = ""

    func startSearch() {
        NotificationCenter.default.post(name: .planchetteSurfaceSearch, object: nil,
                                        userInfo: ["sessionID": sessionID, "event": "start", "needle": searchNeedle])
    }

    func search(_ needle: String) {
        searchNeedle = needle
        // A durable terminal shows tmux's alternate screen: VTE holds no scrollback of
        // it, so tmux searches its own history (copy mode), as on macOS.
        if isDurableTerminal {
            let id = sessionID
            if needle.isEmpty { tmux { Durable.endSearch(in: id) } } else { tmux { _ = Durable.search(needle, in: id) } }
            return
        }
        let escaped = NSRegularExpression.escapedPattern(for: needle)
        let regex = needle.isEmpty ? nil : vte_regex_new_for_search(escaped, -1, UInt32(PCRE2_CASELESS_FLAG | PCRE2_MULTILINE_FLAG), nil)
        vte_terminal_search_set_regex(vte, regex, 0)
        vte_terminal_search_set_wrap_around(vte, 1)
        if let regex { vte_regex_unref(regex) }
        if !needle.isEmpty { vte_terminal_search_find_previous(vte) }
    }

    func navigateSearch(next forward: Bool) {
        if isDurableTerminal {
            let id = sessionID
            tmux { Durable.step(older: !forward, in: id) }
            return
        }
        if forward { vte_terminal_search_find_next(vte) } else { vte_terminal_search_find_previous(vte) }
    }

    func endSearch() {
        if isDurableTerminal {
            let id = sessionID
            tmux { Durable.endSearch(in: id) }
        }
        searchNeedle = ""
        vte_terminal_search_set_regex(vte, nil, 0)
        NotificationCenter.default.post(name: .planchetteSurfaceSearch, object: nil,
                                        userInfo: ["sessionID": sessionID, "event": "end"])
    }
}

/// tmux runs off the main thread, one command after the other (a search, then its steps).
private let tmuxQueue = DispatchQueue(label: "planchette.linux.tmux-search")
private func tmux(_ work: @escaping () -> Void) { tmuxQueue.async(execute: work) }

/// PCRE2 flags VTE takes (the header does not export them to Swift).
let PCRE2_CASELESS_FLAG: Int = 0x0000_0008
let PCRE2_MULTILINE_FLAG: Int = 0x0000_0400

/// What a Ctrl-click opens: `path/to/file.ext:line(:col)`. `FileLink` decides
/// what it resolves to; this only finds candidates on screen.
enum FileLinkPattern {
    static let pcre = #"[A-Za-z0-9_./~-]*[A-Za-z0-9_-]\.[A-Za-z0-9]+(:[0-9]+){1,2}"#
}

func withCStrings<R>(_ strings: [String], _ body: (UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> R) -> R {
    var pointers: [UnsafeMutablePointer<CChar>?] = strings.map { strdup($0) } + [nil]
    defer { for p in pointers { free(p) } }
    return pointers.withUnsafeMutableBufferPointer { body($0.baseAddress!) }
}

/// Keeps terminal views alive independent of the GTK layout, as on macOS.
@MainActor
final class TerminalRegistry {
    static let shared = TerminalRegistry()
    private var views: [UUID: TerminalView] = [:]
    private var writtenScrollback: [UUID: Int] = [:]

    var all: [TerminalView] { Array(views.values) }

    func view(for session: TerminalSession, appState: AppState) -> TerminalView? {
        if let existing = views[session.id] { return existing }

        var command: String?
        var reattachingToLiveAgent = false
        if session.durable, let tmux = Durable.tmuxPath() {
            Durable.writeConfigIfNeeded()
            let shimReady = Durable.writeZshenvIfNeeded()
            let name = Durable.sessionName(for: session.id)
            reattachingToLiveAgent = appState.isRestoring && appState.restoreLiveDurableIDs.contains(session.id)
            let processEnvironment = ProcessInfo.processInfo.environment
            command = Durable.attachCommand(
                tmux: tmux, session: name,
                environment: GhosttySurfaceNSView.planchetteEnvironment(sessionID: session.id)
                    + Durable.shellMarksEnvironment(
                        shell: shimReady ? processEnvironment["SHELL"] : nil,
                        userZDOTDIR: processEnvironment["ZDOTDIR"],
                        zshDirectory: Durable.zshDirectory.path))
        }

        var initialInput: String? = appState.takeStartInput(for: session.id)
        if appState.isRestoring && !reattachingToLiveAgent {
            let sbPath = AppState.scrollbackURL(for: session.id).path
            let pending = try? String(contentsOf: AppState.pendingInputURL(for: session.id), encoding: .utf8)
            initialInput = RestoreCommand.input(
                hasScrollback: FileManager.default.fileExists(atPath: sbPath),
                scrollbackPath: sbPath,
                startupCommand: session.startupCommand,
                claudeSessionID: appState.restoreResumeIDs[session.id],
                resumeClaude: session.resumeClaudeOnRestore,
                agent: session.agentKind,
                pendingInput: pending)
        }

        let view = TerminalView(sessionID: session.id, workingDirectory: session.currentDirectory,
                                initialInput: initialInput, command: command)
        let id = session.id
        view.onFocus = { [weak appState] in
            appState?.markSeen(id)
            appState?.focusPane(id)
            appState?.wakeClaude(id)
        }
        view.isActive = { [weak appState] in
            guard let appState, let session = appState.sessions[id] else { return false }
            let window = appState.windowContaining(groupID: session.groupID)
            return window?.selectedGroupID == session.groupID
                && appState.groups.first { $0.id == session.groupID }?.activeSessionID == id
        }
        view.hasLiveClaude = { [weak appState] in appState?.hasLiveClaude(id) ?? false }
        view.isDurableTerminal = command != nil
        view.createSurface()
        views[id] = view
        return view
    }

    func close(_ id: UUID) {
        views[id]?.destroySurface()
        if let view = views[id] {
            detach(view.widget)
            g_object_unref(raw(view.widget))
        }
        views[id] = nil
        writtenScrollback[id] = nil
    }

    func existingView(_ id: UUID) -> TerminalView? { views[id] }

    /// Each live terminal's scrollback as plain text into `dir` (0600: it can hold
    /// secrets), only when it changed since the last write.
    func saveScrollback(to dir: URL, sync: Bool = false) {
        var writes: [(URL, String)] = []
        for (id, view) in views {
            guard let text = view.readScrollback(), !text.isEmpty else { continue }
            let url = dir.appendingPathComponent("\(id.uuidString).txt")
            let digest = text.hashValue
            guard sync || writtenScrollback[id] != digest || !FileManager.default.fileExists(atPath: url.path) else { continue }
            writtenScrollback[id] = digest
            writes.append((url, text))
        }
        let write = {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            for (url, text) in writes {
                FileManager.default.createFile(atPath: url.path, contents: Data(text.utf8), attributes: [.posixPermissions: 0o600])
            }
        }
        if sync { write() } else { DispatchQueue.global(qos: .utility).async(execute: write) }
    }
}
