import CGtk
import Foundation

/// The window chrome around the shared logic: CSS, modal alerts, prompts,
/// the folder picker, the quick switcher and Settings.

enum Style {
    /// The state colors are `AttentionState.tint`'s (AppleShims `Color`), so a state
    /// reads the same here as on macOS.
    @MainActor static func install() {
        var css = """
        .sidebar { background: alpha(currentColor, 0.03); }
        .project { padding: 4px 6px; font-weight: bold; }
        .terminal { padding: 2px 6px 2px 22px; }
        .selected { background: alpha(#3584e4, 0.22); border-radius: 6px; }
        .badge { border-radius: 8px; padding: 0 6px; font-size: 0.8em; font-weight: bold; }
        .chip { border-radius: 8px; padding: 0 6px; font-size: 0.8em; font-weight: bold; }
        .tab-bar { padding: 2px 4px; border-bottom: 1px solid alpha(currentColor, 0.12); }
        .tab { padding: 2px 6px; border-radius: 6px; }
        .tab-close { min-height: 16px; min-width: 16px; padding: 0; }
        .inbox { padding: 6px; border-left: 1px solid alpha(currentColor, 0.12); }
        .inbox-item { padding: 6px; }
        .find-bar { padding: 4px; }
        .age { font-size: 0.8em; }
        .empty { font-size: 1.2em; }
        .menu-item { padding: 4px 10px; }
        .attention { color: \(AttentionState.waiting.tint.css); }
        .switcher-row { padding: 6px 10px; }
        """
        for state in [AttentionState.ready, .running, .waiting, .error, .free] {
            let c = state.tint.css
            css += "\n.state-dot.state-\(state.rawValue) { color: \(c); }"
            css += "\n.badge.state-\(state.rawValue), .chip.state-\(state.rawValue) { color: \(c); background: alpha(\(c), 0.18); }"
        }
        for color in SessionColor.allCases {
            if let c = color.color { css += "\n.color-dot.color-\(color.rawValue) { color: \(c.css); }" }
        }
        let provider = gtk_css_provider_new()!
        gtk_css_provider_load_from_string(provider, css)
        gtk_style_context_add_provider_for_display(gdk_display_get_default(), OpaquePointer(provider), UInt32(GTK_STYLE_PROVIDER_PRIORITY_APPLICATION))
    }
}

@MainActor
enum Dialogs {
    /// AppKit's `runModal`: a modal window and a nested main loop until a button answers.
    /// Only for callers in a GTK callback (a click, a key, activate, close-request). From
    /// async code use `presentAlert` (via `ModalAlert.run`): code on the main queue runs
    /// inside the Foundation pump's GLib source, and GLib does not dispatch that source
    /// again while it is on the stack — a nested loop there stops the main queue.
    static func runAlert(_ alert: NSAlert, parent: Widget?) -> Int {
        var answer: Int?
        presentAlert(alert, parent: parent) { answer = $0 }
        while answer == nil { g_main_context_iteration(nil, 1) }
        return answer ?? -1
    }

    /// Show `alert` without blocking; `done` gets the index of the button (-1: closed).
    static func presentAlert(_ alert: NSAlert, parent: Widget?, _ done: @escaping (Int) -> Void) {
        let dialog = gtk_window_new()!
        let win: UnsafeMutablePointer<GtkWindow> = cast(raw(dialog))
        gtk_window_set_modal(win, 1)
        gtk_window_set_title(win, alert.messageText)
        gtk_window_set_resizable(win, 0)
        if let parent { gtk_window_set_transient_for(win, cast(raw(parent))) }
        let content = box(GTK_ORIENTATION_VERTICAL, spacing: 12)
        gtk_widget_set_margin_top(content, 18); gtk_widget_set_margin_bottom(content, 18)
        gtk_widget_set_margin_start(content, 18); gtk_widget_set_margin_end(content, 18)
        let title = label(alert.messageText, css: ["title-4"])
        gtk_label_set_wrap(OpaquePointer(title), 1)
        gtk_label_set_ellipsize(OpaquePointer(title), PANGO_ELLIPSIZE_NONE)
        append(content, title)
        if !alert.informativeText.isEmpty {
            let body = label(alert.informativeText)
            gtk_label_set_wrap(OpaquePointer(body), 1)
            gtk_label_set_ellipsize(OpaquePointer(body), PANGO_ELLIPSIZE_NONE)
            gtk_label_set_max_width_chars(OpaquePointer(body), 60)
            append(content, body)
        }
        // Answered once: a button destroys the window itself; the title bar's X lets GTK
        // destroy it (close-request answers false), so it is never destroyed twice.
        var answered = false
        let finish: (Int, Bool) -> Void = { index, destroy in
            guard !answered else { return }
            answered = true
            if destroy { gtk_window_destroy(win) }
            done(index)
        }
        let buttons = box(GTK_ORIENTATION_HORIZONTAL, spacing: 8)
        gtk_widget_set_halign(buttons, GTK_ALIGN_END)
        let titles = alert.buttons.isEmpty ? ["OK"] : alert.buttons
        for (index, text) in titles.enumerated() {
            append(buttons, button(label: text, css: index == 0 ? ["suggested-action"] : []) { finish(index, true) })
        }
        append(content, buttons)
        gtk_window_set_child(win, content)
        onBool(raw(dialog), "close-request") { finish(-1, false); return false }
        // Escape cancels, as the title bar's X does (the same close-request path).
        let keys = gtk_event_controller_key_new()!
        onKeyPressed(raw(keys)) { keyval, _, _ in
            guard Int32(keyval) == GDK_KEY_Escape else { return false }
            gtk_window_close(win)
            return true
        }
        gtk_widget_add_controller(dialog, keys)
        gtk_window_present(win)
    }

    /// One line of text, as `AppState.promptText` asks for it on macOS.
    static func prompt(parent: Widget?, title: String, value: String, _ done: @escaping (String) -> Void) {
        let dialog = gtk_window_new()!
        let win: UnsafeMutablePointer<GtkWindow> = cast(raw(dialog))
        gtk_window_set_modal(win, 1)
        gtk_window_set_title(win, title)
        if let parent { gtk_window_set_transient_for(win, cast(raw(parent))) }
        let content = box(GTK_ORIENTATION_VERTICAL, spacing: 10)
        gtk_widget_set_margin_top(content, 14); gtk_widget_set_margin_bottom(content, 14)
        gtk_widget_set_margin_start(content, 14); gtk_widget_set_margin_end(content, 14)
        append(content, label(title, css: ["heading"]))
        let entry = gtk_entry_new()!
        gtk_editable_set_text(OpaquePointer(entry), value)
        gtk_widget_set_size_request(entry, 320, -1)
        append(content, entry)
        let commit = {
            let text = String(cString: gtk_editable_get_text(OpaquePointer(entry)))
            gtk_window_destroy(win)
            done(text.trimmingCharacters(in: .whitespaces))
        }
        on(raw(entry), "activate", commit)
        let buttons = box(GTK_ORIENTATION_HORIZONTAL, spacing: 8)
        gtk_widget_set_halign(buttons, GTK_ALIGN_END)
        append(buttons, button(label: L10n.t(.cancel)) { gtk_window_destroy(win) })
        append(buttons, button(label: "OK", css: ["suggested-action"], commit))
        append(content, buttons)
        gtk_window_set_child(win, content)
        gtk_window_present(win)
    }

    private final class FolderRequest {
        let done: (String?) -> Void
        init(_ done: @escaping (String?) -> Void) { self.done = done }
    }

    /// The desktop's folder picker (GtkFileDialog, through the portal where there is one).
    static func chooseFolder(parent: Widget?, title: String, _ done: @escaping (String?) -> Void) {
        let dialog = gtk_file_dialog_new()!
        gtk_file_dialog_set_title(dialog, title)
        gtk_file_dialog_set_modal(dialog, 1)
        let home = g_file_new_for_path(NSHomeDirectory())
        gtk_file_dialog_set_initial_folder(dialog, home)
        g_object_unref(raw(home))
        let request = Unmanaged.passRetained(FolderRequest(done)).toOpaque()
        gtk_file_dialog_select_folder(dialog, parent.map { cast(raw($0)) }, nil, { source, result, data in
            let request = Unmanaged<FolderRequest>.fromOpaque(data!).takeRetainedValue()
            var error: UnsafeMutablePointer<GError>?
            let file = gtk_file_dialog_select_folder_finish(OpaquePointer(source), result, &error)
            if let error { g_error_free(error) }
            let path = file.flatMap { takeString(g_file_get_path($0)) }
            if let file { g_object_unref(raw(file)) }
            g_object_unref(source)
            MainActor.assumeIsolated { request.done(path) }
        }, request)
    }
}

/// The quick switcher (⌃⇧K): every terminal, ranked by `SearchRanking` as you type.
@MainActor
final class QuickSwitcher {
    static let shared = QuickSwitcher()
    private var dialog: Widget?
    private var list: Widget?
    private var entries: [SearchEntry] = []
    /// `entries` split and folded once per opening, so a key only compares.
    private var prepared: [PreparedSearchEntry] = []
    private var hits: [SearchHit] = []
    private weak var appState: AppState?

    var isOpen: Bool { dialog != nil }

    /// Opens when `AppState.quickSwitcherWindowID` is set, closes when it is cleared.
    func sync(appState: AppState, parent: Widget?) {
        self.appState = appState
        if appState.quickSwitcherWindowID != nil, dialog == nil { open(parent: parent) }
        if appState.quickSwitcherWindowID == nil, dialog != nil { close() }
    }

    private func open(parent: Widget?) {
        guard let appState else { return }
        entries = appState.searchEntries()
        prepared = entries.map(SearchRanking.prepare)
        let window = gtk_window_new()!
        let win: UnsafeMutablePointer<GtkWindow> = cast(raw(window))
        dialog = window
        gtk_window_set_modal(win, 1)
        gtk_window_set_decorated(win, 0)
        gtk_window_set_default_size(win, 560, 420)
        if let parent { gtk_window_set_transient_for(win, cast(raw(parent))) }
        let content = box(GTK_ORIENTATION_VERTICAL, spacing: 6)
        gtk_widget_set_margin_top(content, 10); gtk_widget_set_margin_bottom(content, 10)
        gtk_widget_set_margin_start(content, 10); gtk_widget_set_margin_end(content, 10)
        let entry = gtk_search_entry_new()!
        append(content, entry)
        let list = gtk_list_box_new()!
        self.list = list
        let scroll = gtk_scrolled_window_new()!
        gtk_scrolled_window_set_child(OpaquePointer(scroll), list)
        expand(scroll, v: true)
        append(content, scroll)
        gtk_window_set_child(win, content)
        on(raw(entry), "search-changed") { [weak self] in
            self?.rank(String(cString: gtk_editable_get_text(OpaquePointer(entry))))
        }
        on(raw(entry), "activate") { [weak self] in self?.choose(self?.selectedIndex() ?? 0) }
        on(raw(entry), "stop-search") { [weak self] in self?.appState?.quickSwitcherWindowID = nil }
        let keys = gtk_event_controller_key_new()!
        onKeyPressed(raw(keys)) { [weak self] keyval, _, _ in
            guard let self, let list = self.list else { return false }
            let step: Int32
            switch Int32(keyval) {
            case GDK_KEY_Down: step = 1
            case GDK_KEY_Up: step = -1
            case GDK_KEY_Escape: self.appState?.quickSwitcherWindowID = nil; return true
            default: return false
            }
            let next = max(0, min(Int32(self.hits.count) - 1, Int32(self.selectedIndex()) + step))
            if let row = gtk_list_box_get_row_at_index(OpaquePointer(list), next) {
                gtk_list_box_select_row(OpaquePointer(list), row)
            }
            return true
        }
        gtk_widget_add_controller(entry, keys)
        onPointer(raw(list), "row-activated") { [weak self] row in
            guard let self, let row else { return }
            self.choose(Int(gtk_list_box_row_get_index(cast(row))))
        }
        onBool(raw(window), "close-request") { [weak self] in
            self?.dialog = nil
            self?.appState?.quickSwitcherWindowID = nil
            return false
        }
        rank("")
        gtk_window_present(win)
        gtk_widget_grab_focus(entry)
    }

    private func selectedIndex() -> Int {
        guard let list, let row = gtk_list_box_get_selected_row(OpaquePointer(list)) else { return 0 }
        return Int(gtk_list_box_row_get_index(row))
    }

    private func rank(_ query: String) {
        guard let list, let appState else { return }
        if query.isEmpty {
            // No query: what wants you first, then everything by name.
            let order = appState.attentionQueue.map(\.id)
            let sorted = entries.sorted { a, b in
                let ia = order.firstIndex(of: a.id) ?? Int.max, ib = order.firstIndex(of: b.id) ?? Int.max
                return ia != ib ? ia < ib : a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
            }
            hits = sorted.map { SearchHit(id: $0.id, score: 0, matches: [:], hint: nil) }
        } else {
            hits = SearchRanking.rank(query, in: prepared)
        }
        while let row = gtk_widget_get_first_child(list) { gtk_list_box_remove(OpaquePointer(list), row) }
        for hit in hits.prefix(50) {
            guard let entry = entries.first(where: { $0.id == hit.id }) else { continue }
            let state = appState.sessions[hit.id]?.state ?? .free
            let row = box(GTK_ORIENTATION_HORIZONTAL, spacing: 8, css: ["switcher-row"])
            append(row, label("●", css: ["state-dot", "state-\(state.rawValue)"]))
            let text = box(GTK_ORIENTATION_VERTICAL)
            append(text, label(entry.title, css: ["heading"]))
            append(text, label([entry.project, entry.branch, entry.path].filter { !$0.isEmpty }.joined(separator: " · "), css: ["dim-label"]))
            expand(text, h: true)
            append(row, text)
            gtk_list_box_append(OpaquePointer(list), row)
        }
        if let first = gtk_list_box_get_row_at_index(OpaquePointer(list), 0) {
            gtk_list_box_select_row(OpaquePointer(list), first)
        }
    }

    private func choose(_ index: Int) {
        guard index < hits.count, let appState else { return }
        let id = hits[index].id
        appState.quickSwitcherWindowID = nil
        close()
        appState.focusSession(id)
    }

    private func close() {
        guard let dialog else { return }
        self.dialog = nil
        list = nil
        gtk_window_destroy(cast(raw(dialog)))
    }
}

/// Settings: what the Linux app offers of macOS's Settings window.
@MainActor
enum SettingsWindow {
    private static var open: Widget?

    static func show(appState: AppState, parent: Widget) {
        if let open { gtk_window_present(cast(raw(open))); return }
        let window = gtk_window_new()!
        open = window
        let win: UnsafeMutablePointer<GtkWindow> = cast(raw(window))
        gtk_window_set_title(win, L10n.t(.settingsTitle))
        gtk_window_set_transient_for(win, cast(raw(parent)))
        gtk_window_set_default_size(win, 460, -1)
        let content = box(GTK_ORIENTATION_VERTICAL, spacing: 14)
        gtk_widget_set_margin_top(content, 18); gtk_widget_set_margin_bottom(content, 18)
        gtk_widget_set_margin_start(content, 18); gtk_widget_set_margin_end(content, 18)

        let languages = AppLanguage.allCases
        append(content, choice(L10n.t(.language), languages.map(\.displayName),
                               selected: languages.firstIndex(of: appState.language) ?? 0) { index in
            appState.language = languages[index]
        })
        let appearances = AppAppearance.allCases
        append(content, choice(L10n.t(.appearance), appearances.map(\.displayName),
                               selected: appearances.firstIndex(of: appState.appearance) ?? 0) { index in
            appState.appearance = appearances[index]
            appearances[index].apply()
        })
        append(content, toggle(L10n.t(.askBeforeRestore), L10n.t(.askBeforeRestoreHelp), isOn: appState.askBeforeRestore) {
            appState.askBeforeRestore = $0
        })
        let durableHelp = Durable.isAvailable ? L10n.t(.durableHelp) : L10n.t(.durableMissingTmux)
        append(content, toggle(L10n.t(.durableSection), durableHelp, isOn: appState.durableTerminals) {
            appState.durableTerminals = $0
        })
        let keys = label("""
        Ctrl+Shift+T  \(L10n.t(.addTerminal))      Ctrl+Shift+N  \(L10n.t(.newProject))
        Ctrl+Shift+D / E  \(L10n.t(.splitRight)) / \(L10n.t(.splitDown))
        Ctrl+Shift+K  \(L10n.t(.quickSwitcher))      Ctrl+Shift+F  \(L10n.t(.findMenu))
        Ctrl+Shift+C / V  \(L10n.t(.menuCopy)) / \(L10n.t(.menuPaste))      Ctrl+Shift+W  \(L10n.t(.close))
        Ctrl+Tab / Ctrl+Shift+Tab, Alt+1…9, Ctrl+Click: file:line → IDE
        """, css: ["dim-label", "monospace"])
        gtk_label_set_ellipsize(OpaquePointer(keys), PANGO_ELLIPSIZE_NONE)
        append(content, keys)
        gtk_window_set_child(win, content)
        onBool(raw(window), "close-request") { open = nil; return false }
        gtk_window_present(win)
    }

    private static func choice(_ title: String, _ options: [String], selected: Int, _ changed: @escaping (Int) -> Void) -> Widget {
        let row = box(GTK_ORIENTATION_HORIZONTAL, spacing: 12)
        let name = label(title)
        expand(name, h: true)
        append(row, name)
        let dropdown = withCStrings(options) { strings in
            gtk_drop_down_new_from_strings(UnsafePointer(OpaquePointer(strings)))
        }!
        gtk_drop_down_set_selected(OpaquePointer(dropdown), guint(selected))
        onPointer(raw(dropdown), "notify::selected") { _ in
            changed(Int(gtk_drop_down_get_selected(OpaquePointer(dropdown))))
        }
        append(row, dropdown)
        return row
    }

    private static func toggle(_ title: String, _ help: String, isOn: Bool, _ changed: @escaping (Bool) -> Void) -> Widget {
        let check = gtk_check_button_new_with_label(title)!
        gtk_check_button_set_active(cast(raw(check)), isOn ? 1 : 0)
        gtk_widget_set_tooltip_text(check, help)
        on(raw(check), "toggled") {
            changed(gtk_check_button_get_active(cast(raw(check))) != 0)
        }
        return check
    }
}
