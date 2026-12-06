import CGtk
import Foundation

/// One Planchette window: the project panel on the left, the tab bar and the
/// terminals of the selected project in the middle, the notifications panel on
/// the right. Everything is drawn from `AppState`; a part is rebuilt only when
/// what it shows changed (`signature`).
@MainActor
final class MainWindow {
    let window: Widget
    let model = NSWindow()
    let windowID: UUID
    var onClosed: ((UUID) -> Void)?
    var isLastWindow: (() -> Bool)?

    private unowned let appState: AppState
    private let sidebarList: Widget
    private let tabBar: Widget
    private let terminalArea: Widget
    private let inbox: Widget
    private let inboxList: Widget
    private let inboxButton: Widget
    private let findBar: Widget
    private let findEntry: Widget
    private let emptyLabel: Widget
    private var sidebarSignature = ""
    private var tabsSignature = ""
    private var areaSignature = ""
    private var inboxSignature = ""
    private var closing = false
    /// A context menu is open: the sidebar is not rebuilt under it.
    private var menuOpen = false

    init(app: UnsafeMutablePointer<GtkApplication>, appState: AppState, windowID: UUID) {
        self.appState = appState
        self.windowID = windowID
        window = gtk_application_window_new(app)
        gtk_window_set_default_size(cast(raw(window)), 1280, 800)
        gtk_window_set_title(cast(raw(window)), "Planchette")

        // Header bar: the actions the macOS toolbar and menus carry.
        let header = gtk_header_bar_new()!
        gtk_window_set_titlebar(cast(raw(window)), header)
        inboxButton = gtk_toggle_button_new()
        gtk_button_set_icon_name(cast(raw(inboxButton)), "preferences-system-notifications-symbolic")
        gtk_widget_set_tooltip_text(inboxButton, L10n.t(.notificationsPanelHelp))

        sidebarList = gtk_list_box_new()
        gtk_widget_add_css_class(sidebarList, "navigation-sidebar")
        gtk_list_box_set_selection_mode(OpaquePointer(sidebarList), GTK_SELECTION_NONE)
        tabBar = box(GTK_ORIENTATION_HORIZONTAL, spacing: 2, css: ["tab-bar"])
        terminalArea = box(GTK_ORIENTATION_VERTICAL)
        expand(terminalArea, h: true, v: true)
        inbox = box(GTK_ORIENTATION_VERTICAL, spacing: 4, css: ["inbox"])
        inboxList = gtk_list_box_new()
        gtk_list_box_set_selection_mode(OpaquePointer(inboxList), GTK_SELECTION_NONE)
        findBar = box(GTK_ORIENTATION_HORIZONTAL, spacing: 4, css: ["find-bar"])
        findEntry = gtk_search_entry_new()
        emptyLabel = label(L10n.t(.noProjectsYet), css: ["dim-label", "empty"])

        model.onRaise = { [weak self] in self?.present() }
        model.onClose = { [weak self] in self?.close() }
        model.onFocusView = { view in (view as? TerminalView)?.focus() }
        WindowRegistry.shared.register(windowID, window: model)

        buildHeader(header)
        buildBody()
        connectWindow()
    }

    func present() { gtk_window_present(cast(raw(window))) }

    func close() { gtk_window_close(cast(raw(window))) }

    func destroy() {
        closing = true
        detachTerminals(in: terminalArea)
        gtk_window_destroy(cast(raw(window)))
    }

    private var windowModel: WindowModel? { appState.windows.first { $0.id == windowID } }

    private var selectedGroup: SessionGroup? {
        guard let id = windowModel?.selectedGroupID else { return nil }
        return appState.groups.first { $0.id == id }
    }

    // MARK: Layout

    private func buildHeader(_ header: Widget) {
        let newProject = button(icon: "folder-new-symbolic", tooltip: L10n.t(.newProjectHelp)) { [weak self] in
            self?.chooseProjectFolder()
        }
        let newTerminal = button(icon: "tab-new-symbolic", tooltip: L10n.t(.addTerminalHelp)) { [weak self] in
            self?.addTerminal()
        }
        let splitRight = button(icon: "view-dual-symbolic", tooltip: L10n.t(.splitRightHelp)) { [weak self] in
            self?.appState.splitInKeyWindow(edge: .right)
        }
        let splitDown = button(icon: "view-paged-symbolic", tooltip: L10n.t(.splitDownHelp)) { [weak self] in
            self?.appState.splitInKeyWindow(edge: .bottom)
        }
        gtk_header_bar_pack_start(OpaquePointer(header), newProject)
        gtk_header_bar_pack_start(OpaquePointer(header), newTerminal)
        gtk_header_bar_pack_start(OpaquePointer(header), splitRight)
        gtk_header_bar_pack_start(OpaquePointer(header), splitDown)

        let menu = button(icon: "open-menu-symbolic", tooltip: L10n.t(.settingsTitle)) { [weak self] in
            guard let self else { return }
            SettingsWindow.show(appState: self.appState, parent: self.window)
        }
        let search = button(icon: "system-search-symbolic", tooltip: L10n.t(.quickSwitcherHelp)) { [weak self] in
            self?.appState.showQuickSwitcher()
        }
        gtk_header_bar_pack_end(OpaquePointer(header), menu)
        gtk_header_bar_pack_end(OpaquePointer(header), inboxButton)
        gtk_header_bar_pack_end(OpaquePointer(header), search)
        onPointer(raw(inboxButton), "notify::active") { [weak self] _ in
            guard let self else { return }
            setVisible(self.inbox, gtk_toggle_button_get_active(cast(raw(self.inboxButton))) != 0)
        }
    }

    private func buildBody() {
        let outer = gtk_paned_new(GTK_ORIENTATION_HORIZONTAL)!
        let sidebarScroll = gtk_scrolled_window_new()!
        gtk_scrolled_window_set_child(OpaquePointer(sidebarScroll), sidebarList)
        gtk_scrolled_window_set_policy(OpaquePointer(sidebarScroll), GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC)
        gtk_widget_set_size_request(sidebarScroll, 240, -1)
        gtk_widget_add_css_class(sidebarScroll, "sidebar")

        let center = box(GTK_ORIENTATION_VERTICAL)
        append(center, tabBar)
        append(center, findBar)
        append(center, terminalArea)
        append(center, emptyLabel)
        expand(center, h: true, v: true)
        expand(emptyLabel, h: true, v: true)
        gtk_label_set_xalign(OpaquePointer(emptyLabel), 0.5)

        let inboxTitle = label(L10n.t(.notificationsPanel), css: ["heading"])
        append(inbox, inboxTitle)
        let inboxScroll = gtk_scrolled_window_new()!
        gtk_scrolled_window_set_child(OpaquePointer(inboxScroll), inboxList)
        expand(inboxScroll, v: true)
        append(inbox, inboxScroll)
        gtk_widget_set_size_request(inbox, 280, -1)
        setVisible(inbox, false)

        let main = box(GTK_ORIENTATION_HORIZONTAL)
        append(main, center)
        append(main, inbox)

        gtk_paned_set_start_child(OpaquePointer(outer), sidebarScroll)
        gtk_paned_set_end_child(OpaquePointer(outer), main)
        gtk_paned_set_resize_start_child(OpaquePointer(outer), 0)
        gtk_paned_set_shrink_start_child(OpaquePointer(outer), 0)
        gtk_paned_set_position(OpaquePointer(outer), 260)
        gtk_window_set_child(cast(raw(window)), outer)

        // ⌃⇧F: find in the terminal in front.
        gtk_widget_set_hexpand(findEntry, 1)
        append(findBar, findEntry)
        append(findBar, button(icon: "go-up-symbolic", tooltip: L10n.t(.findPreviousHelp)) { [weak self] in
            self?.frontTerminal?.navigateSearch(next: false)
        })
        append(findBar, button(icon: "go-down-symbolic", tooltip: L10n.t(.findNextHelp)) { [weak self] in
            self?.frontTerminal?.navigateSearch(next: true)
        })
        append(findBar, button(icon: "window-close-symbolic", tooltip: L10n.t(.findCloseHelp)) { [weak self] in
            self?.endFind()
        })
        setVisible(findBar, false)
        on(raw(findEntry), "search-changed") { [weak self] in
            guard let self else { return }
            self.frontTerminal?.search(String(cString: gtk_editable_get_text(OpaquePointer(self.findEntry))))
        }
        on(raw(findEntry), "activate") { [weak self] in self?.frontTerminal?.navigateSearch(next: false) }
        on(raw(findEntry), "stop-search") { [weak self] in self?.endFind() }
    }

    private func connectWindow() {
        onPointer(raw(window), "notify::is-active") { [weak self] _ in
            guard let self else { return }
            let active = gtk_window_is_active(cast(raw(self.window))) != 0
            self.model.isKeyWindow = active
            NSApp.isActive = NSWindow.all.contains { $0.isKeyWindow }
            if active { self.appState.markFrontTerminalSeen() } else { self.appState.saveNow() }
        }
        onBool(raw(window), "close-request") { [weak self] in
            guard let self, !self.closing else { return false }
            // The last window is the app: quitting asks first, and a cancel keeps it open.
            if self.isLastWindow?() == true {
                PlanchetteLinuxApp.shared.quit()
                return true
            }
            self.closing = true
            self.detachTerminals(in: self.terminalArea)
            self.onClosed?(self.windowID)
            return false
        }
        let keys = gtk_event_controller_key_new()!
        gtk_event_controller_set_propagation_phase(keys, GTK_PHASE_CAPTURE)
        onKeyPressed(raw(keys)) { [weak self] keyval, keycode, state in
            self?.handleKey(ShortcutKeys.latin(keyval: keyval, keycode: keycode), state) ?? false
        }
        gtk_widget_add_controller(window, keys)
    }

    // MARK: Keys

    /// The macOS menu keys with ⌃⇧ in place of ⌘ (⌃ alone belongs to the shell):
    /// T terminal, N project, W close, D/E split, K search, F find, C/V copy/paste,
    /// I notifications, Q quit; Ctrl+, settings; ⌃Tab/⌃⇧Tab cycle; Alt+1…9 tabs.
    private func handleKey(_ keyval: UInt32, _ state: GdkModifierType) -> Bool {
        let mods = state.rawValue & (GDK_CONTROL_MASK.rawValue | GDK_SHIFT_MASK.rawValue | GDK_ALT_MASK.rawValue | GDK_SUPER_MASK.rawValue)
        let ctrl = GDK_CONTROL_MASK.rawValue, shift = GDK_SHIFT_MASK.rawValue, alt = GDK_ALT_MASK.rawValue
        let key = gdk_keyval_to_lower(keyval)
        if key == UInt32(GDK_KEY_Tab) || key == UInt32(GDK_KEY_ISO_Left_Tab) {
            if mods == ctrl { appState.stepTabInKeyWindow(by: 1); return true }
            if mods == ctrl | shift { appState.stepProjectInKeyWindow(by: 1); return true }
            return false
        }
        if mods == alt, key >= UInt32(GDK_KEY_1), key <= UInt32(GDK_KEY_9) {
            appState.selectTabInKeyWindow(digit: Int(key) - Int(GDK_KEY_0))
            return true
        }
        // Ctrl+, (Shift would turn the comma into another key on most layouts).
        if mods == ctrl, key == UInt32(GDK_KEY_comma) {
            SettingsWindow.show(appState: appState, parent: window)
            return true
        }
        guard mods == ctrl | shift else { return false }
        switch Int32(key) {
        case GDK_KEY_t: addTerminal()
        case GDK_KEY_n: chooseProjectFolder()
        case GDK_KEY_w: appState.closeInKeyWindow()
        case GDK_KEY_d: appState.splitInKeyWindow(edge: .right)
        case GDK_KEY_e: appState.splitInKeyWindow(edge: .bottom)
        case GDK_KEY_k: appState.showQuickSwitcher()
        case GDK_KEY_f: startFind()
        // Copy and paste belong to the terminal only while it has the keyboard; in the
        // find field they are the field's.
        case GDK_KEY_c, GDK_KEY_v:
            guard let terminal = focusedTerminal else { return false }
            if Int32(key) == GDK_KEY_c {
                vte_terminal_copy_clipboard_format(cast(raw(terminal.widget)), VTE_FORMAT_TEXT)
            } else {
                vte_terminal_paste_clipboard(cast(raw(terminal.widget)))
            }
        case GDK_KEY_i:
            let on = gtk_toggle_button_get_active(cast(raw(inboxButton))) == 0
            gtk_toggle_button_set_active(cast(raw(inboxButton)), on ? 1 : 0)
        case GDK_KEY_q: PlanchetteLinuxApp.shared.quit()
        default: return false
        }
        return true
    }

    /// The terminal that has the keyboard, if one does.
    private var focusedTerminal: TerminalView? {
        TerminalRegistry.shared.all.first { gtk_widget_has_focus($0.widget) != 0 }
    }

    private var frontTerminal: TerminalView? {
        guard let id = selectedGroup?.activeSessionID else { return nil }
        return TerminalRegistry.shared.existingView(id)
    }

    private func startFind() {
        setVisible(findBar, true)
        gtk_widget_grab_focus(findEntry)
    }

    private func endFind() {
        frontTerminal?.endSearch()
        gtk_editable_set_text(OpaquePointer(findEntry), "")
        setVisible(findBar, false)
        frontTerminal?.focus()
    }

    // MARK: Actions

    private func addTerminal() {
        if let group = selectedGroup {
            appState.addTerminalToGroup(group.id)
        } else {
            chooseProjectFolder()
        }
    }

    private func chooseProjectFolder() {
        Dialogs.chooseFolder(parent: window, title: L10n.t(.newProject)) { [weak self] path in
            guard let self, let path else { return }
            let group = self.appState.addGroup(name: (path as NSString).lastPathComponent, inWindow: self.windowID)
            let session = self.appState.addSession(directory: path, groupID: group.id)
            self.appState.select(session: session)
            self.appState.userOpenedTerminal()
        }
    }

    // MARK: Refresh

    func refresh() {
        guard !closing, let model = windowModel else { return }
        refreshTitle()
        refreshSidebar(model)
        refreshTabs()
        refreshArea()
        refreshInbox()
        setVisible(emptyLabel, model.groupIDs.isEmpty)
    }

    private func refreshTitle() {
        let waiting = appState.sessions.values.filter { $0.state.needsAttention && !appState.isMuted($0) }.count
        let title = waiting > 0 ? "Planchette (\(waiting))" : "Planchette"
        gtk_window_set_title(cast(raw(window)), title)
    }

    // The project panel: folders, projects and their terminals, with their states.
    private func refreshSidebar(_ model: WindowModel) {
        let groups = model.groupIDs.compactMap { id in appState.groups.first { $0.id == id } }
        var signature = "\(model.selectedGroupID?.uuidString ?? "")|"
        for group in groups {
            signature += "\(group.id)\(group.name)\(group.color.rawValue)\(group.favorite)\(group.activeSessionID?.uuidString ?? "")|"
            for session in appState.sessions(in: group) {
                signature += "\(session.id)\(appState.tabName(for: session))\(session.state.rawValue)\(session.seen)\(appState.isMuted(session));"
            }
        }
        guard signature != sidebarSignature, !menuOpen else { return }
        sidebarSignature = signature

        while let row = gtk_widget_get_first_child(sidebarList) {
            gtk_list_box_remove(OpaquePointer(sidebarList), row)
        }
        for group in groups {
            let selected = group.id == model.selectedGroupID
            let header = box(GTK_ORIENTATION_HORIZONTAL, spacing: 6, css: selected ? ["project", "selected"] : ["project"])
            append(header, colorDot(group.color))
            let name = label((group.favorite ? "★ " : "") + group.name, css: ["project-name"])
            expand(name, h: true)
            append(header, name)
            let all = appState.sessions(in: group).filter { !appState.isMuted($0) }
            for state in [AttentionState.error, .waiting] {
                let count = all.filter { $0.state == state }.count
                if count > 0 { append(header, label("\(count)", css: ["badge", "state-\(state.rawValue)"])) }
            }
            let done = all.filter { $0.state == .ready && !$0.seen }.count
            if done > 0 { append(header, label("\(done)", css: ["badge", "state-ready"])) }
            addRow(header, menu: { [weak self] in self?.projectMenu(group) ?? [] }) { [weak self] in
                guard let self, let group = self.appState.groups.first(where: { $0.id == group.id }) else { return }
                self.appState.select(group: group)
            }
            for session in appState.sessions(in: group) {
                let active = selected && group.activeSessionID == session.id
                let row = box(GTK_ORIENTATION_HORIZONTAL, spacing: 6, css: active ? ["terminal", "selected"] : ["terminal"])
                append(row, stateDot(session.state))
                let title = label(appState.tabName(for: session), css: ["terminal-name"])
                expand(title, h: true)
                append(row, title)
                if session.state.needsAttention {
                    append(row, label(WaitingTimeText.format(Date().timeIntervalSince(session.stateSince)), css: ["dim-label", "age"]))
                }
                gtk_widget_set_tooltip_text(row, "\(session.state.label) — \(session.currentDirectory)")
                let id = session.id
                addRow(row, menu: { [weak self] in self?.terminalMenu(id) ?? [] }) { [weak self] in
                    guard let self, let session = self.appState.sessions[id] else { return }
                    self.appState.select(session: session)
                }
            }
        }
    }

    private func addRow(_ content: Widget, menu: @escaping () -> [(String, () -> Void)], activate: @escaping () -> Void) {
        let row = gtk_list_box_row_new()!
        gtk_list_box_row_set_child(cast(raw(row)), content)
        gtk_list_box_append(OpaquePointer(sidebarList), row)
        let click = gtk_gesture_click_new()!
        gtk_gesture_single_set_button(click, 0)
        onPressed(raw(click)) { [weak self] _, x, y in
            let button = gtk_gesture_single_get_current_button(click)
            if button == 3 {
                self?.showMenu(menu(), on: content, x: x, y: y)
            } else {
                activate()
            }
        }
        gtk_widget_add_controller(content, click)
    }

    private func projectMenu(_ group: SessionGroup) -> [(String, () -> Void)] {
        let id = group.id
        return [
            (L10n.t(.addTerminal), { [weak self] in self?.appState.addTerminalToGroup(id) }),
            (L10n.t(.rename), { [weak self] in
                guard let self, let group = self.appState.groups.first(where: { $0.id == id }) else { return }
                Dialogs.prompt(parent: self.window, title: L10n.t(.renameGroup), value: group.name) { name in
                    self.appState.updateGroup(id) { $0.name = name }
                }
            }),
            (group.favorite ? L10n.t(.unmakeFavorite) : L10n.t(.makeFavorite), { [weak self] in
                self?.appState.updateGroup(id) { $0.favorite.toggle() }
            }),
            (L10n.t(.closeProject), { [weak self] in self?.appState.closeGroup(id) }),
        ]
    }

    private func terminalMenu(_ id: UUID) -> [(String, () -> Void)] {
        [
            (L10n.t(.rename), { [weak self] in
                guard let self, let session = self.appState.sessions[id] else { return }
                Dialogs.prompt(parent: self.window, title: L10n.t(.renameTerminal), value: self.appState.tabName(for: session)) { name in
                    self.appState.update(id) { $0.customTitle = name.isEmpty ? nil : name }
                }
            }),
            (L10n.t(.markReady), { [weak self] in self?.appState.update(id) { $0.state = .free } }),
            (L10n.t(.close), { [weak self] in
                guard let self, let session = self.appState.sessions[id] else { return }
                TabCloser.confirmAndClose([id], title: L10n.t(.closeTabAlertTitle, self.appState.tabName(for: session)), appState: self.appState)
            }),
        ]
    }

    private func showMenu(_ items: [(String, () -> Void)], on anchor: Widget, x: Double, y: Double) {
        guard !items.isEmpty else { return }
        let popover = gtk_popover_new()!
        // Our own reference: a rebuild of the row can unparent (and would free) the
        // popover before the idle below runs.
        g_object_ref_sink(raw(popover))
        menuOpen = true
        let list = box(GTK_ORIENTATION_VERTICAL, spacing: 2)
        for (title, action) in items {
            let item = button(label: title, css: ["flat", "menu-item"]) {
                gtk_popover_popdown(cast(raw(popover)))
                action()
            }
            append(list, item)
        }
        gtk_popover_set_child(cast(raw(popover)), list)
        gtk_widget_set_parent(popover, anchor)
        var rect = GdkRectangle(x: Int32(x), y: Int32(y), width: 1, height: 1)
        gtk_popover_set_pointing_to(cast(raw(popover)), &rect)
        on(raw(popover), "closed") { [weak self] in
            idle {
                if gtk_widget_get_parent(popover) != nil { gtk_widget_unparent(popover) }
                g_object_unref(raw(popover))
                self?.menuOpen = false
                self?.sidebarSignature = ""
                self?.refresh()
            }
        }
        gtk_popover_popup(cast(raw(popover)))
    }

    // The tab bar of the selected project.
    private func refreshTabs() {
        guard let group = selectedGroup else {
            if tabsSignature != "" { clear(tabBar); tabsSignature = "" }
            return
        }
        let tabs = appState.tabs(of: group)
        let front = appState.currentTab(of: group)
        let signature = tabs.map { tab in
            tab.leaves.map { id in
                "\(id)\(appState.sessions[id].map { appState.tabName(for: $0) + $0.state.rawValue } ?? "")"
            }.joined(separator: ",") + (tab == front ? "*" : "")
        }.joined(separator: "|") + group.id.uuidString + (group.activeSessionID?.uuidString ?? "")
        guard signature != tabsSignature else { return }
        tabsSignature = signature
        clear(tabBar)
        for tab in tabs {
            guard let first = tab.leaves.first, let session = appState.sessions[group.activeSessionID.flatMap { tab.leaves.contains($0) ? $0 : nil } ?? first]
            else { continue }
            let item = box(GTK_ORIENTATION_HORIZONTAL, spacing: 4, css: tab == front ? ["tab", "selected"] : ["tab"])
            append(item, stateDot(worstState(tab.leaves)))
            let title = label(appState.tabName(for: session) + (tab.leaves.count > 1 ? " (\(tab.leaves.count))" : ""))
            append(item, title)
            let leaves = tab.leaves
            let closeButton = button(icon: "window-close-symbolic", css: ["flat", "tab-close"]) { [weak self] in
                guard let self else { return }
                TabCloser.confirmAndClose(leaves, title: L10n.t(.closeTabAlertTitle, self.appState.tabName(for: session)), appState: self.appState)
            }
            append(item, closeButton)
            let click = gtk_gesture_click_new()!
            onPressed(raw(click)) { [weak self] _, _, _ in
                guard let self, let target = self.appState.sessions[first] else { return }
                self.appState.select(session: target)
            }
            gtk_widget_add_controller(item, click)
            append(tabBar, item)
        }
        append(tabBar, button(icon: "list-add-symbolic", tooltip: L10n.t(.addTerminalHelp), css: ["flat"]) { [weak self] in
            self?.addTerminal()
        })
    }

    private func worstState(_ ids: [UUID]) -> AttentionState {
        let states = ids.compactMap { appState.sessions[$0]?.state }
        for state in [AttentionState.error, .waiting, .running, .ready] where states.contains(state) { return state }
        return .free
    }

    // The terminals of the tab in front, laid out as its split tree.
    private func refreshArea() {
        guard let group = selectedGroup, let tab = appState.currentTab(of: group) else {
            if areaSignature != "" {
                detachTerminals(in: terminalArea)
                clear(terminalArea)
                areaSignature = ""
            }
            return
        }
        let signature = "\(group.id)\(describe(tab))"
        if signature != areaSignature {
            areaSignature = signature
            detachTerminals(in: terminalArea)
            clear(terminalArea)
            if let built = build(tab) { append(terminalArea, built) }
        }
        if let active = group.activeSessionID, let view = TerminalRegistry.shared.existingView(active),
           gtk_widget_has_focus(view.widget) == 0, gtk_window_is_active(cast(raw(window))) != 0,
           !QuickSwitcher.shared.isOpen, !menuOpen, gtk_widget_get_visible(findBar) == 0 {
            view.focus()
        }
    }

    private func describe(_ layout: SplitLayout) -> String {
        switch layout {
        case .leaf(let id): return id.uuidString
        case .row(let children): return "r(" + children.map(describe).joined(separator: ",") + ")"
        case .column(let children): return "c(" + children.map(describe).joined(separator: ",") + ")"
        }
    }

    private func build(_ layout: SplitLayout) -> Widget? {
        switch layout {
        case .leaf(let id):
            guard let session = appState.sessions[id],
                  let view = TerminalRegistry.shared.view(for: session, appState: appState)
            else { return nil }
            view.window = model
            return view.widget
        case .row(let children), .column(let children):
            let orientation = { if case .row = layout { return GTK_ORIENTATION_HORIZONTAL } else { return GTK_ORIENTATION_VERTICAL } }()
            let built = children.compactMap(build)
            guard var result = built.first else { return nil }
            // GtkPaned holds two children: nest them right to left.
            for child in built.dropFirst() {
                let paned = gtk_paned_new(orientation)!
                gtk_paned_set_start_child(OpaquePointer(paned), result)
                gtk_paned_set_end_child(OpaquePointer(paned), child)
                gtk_paned_set_wide_handle(OpaquePointer(paned), 1)
                expand(paned, h: true, v: true)
                result = paned
            }
            return result
        }
    }

    /// Take every terminal out of `container` without destroying it: the
    /// registry holds a reference, and the next layout puts it back.
    private func detachTerminals(in container: Widget) {
        for view in TerminalRegistry.shared.all {
            guard let parent = gtk_widget_get_parent(view.widget), isInside(parent, container) else { continue }
            detach(view.widget)
        }
    }

    private func isInside(_ widget: Widget, _ container: Widget) -> Bool {
        var current: Widget? = widget
        while let w = current {
            if w == container { return true }
            current = gtk_widget_get_parent(w)
        }
        return false
    }

    // The notifications panel: what wants you, in triage order.
    private func refreshInbox() {
        let queue = appState.attentionQueue
        let signature = "q" + queue.map { "\($0.id)\($0.state.rawValue)\($0.lastMessage ?? "")" }.joined(separator: "|")
        gtk_widget_set_tooltip_text(inboxButton, queue.isEmpty ? L10n.t(.notificationsPanelHelp) : "\(L10n.t(.notificationsPanel)) (\(queue.count))")
        if queue.isEmpty { gtk_widget_remove_css_class(inboxButton, "attention") } else { gtk_widget_add_css_class(inboxButton, "attention") }
        guard signature != inboxSignature else { return }
        inboxSignature = signature
        while let row = gtk_widget_get_first_child(inboxList) {
            gtk_list_box_remove(OpaquePointer(inboxList), row)
        }
        if queue.isEmpty {
            let quiet = label(L10n.t(.allQuiet), css: ["dim-label", "inbox-item"])
            gtk_label_set_wrap(OpaquePointer(quiet), 1)
            gtk_list_box_append(OpaquePointer(inboxList), quiet)
        }
        for session in queue {
            let item = box(GTK_ORIENTATION_VERTICAL, spacing: 2, css: ["inbox-item"])
            let top = box(GTK_ORIENTATION_HORIZONTAL, spacing: 6)
            append(top, label(session.state.label, css: ["chip", "state-\(session.state.rawValue)"]))
            let name = label(appState.tabName(for: session), css: ["terminal-name"])
            expand(name, h: true)
            append(top, name)
            append(top, label(WaitingTimeText.format(Date().timeIntervalSince(session.stateSince)), css: ["dim-label", "age"]))
            append(item, top)
            if let group = appState.group(of: session) { append(item, label(group.name, css: ["dim-label"])) }
            if let message = session.lastMessage, !message.isEmpty {
                let body = label(message, css: ["message"])
                gtk_label_set_wrap(OpaquePointer(body), 1)
                gtk_label_set_lines(OpaquePointer(body), 3)
                append(item, body)
            }
            let row = gtk_list_box_row_new()!
            gtk_list_box_row_set_child(cast(raw(row)), item)
            gtk_list_box_append(OpaquePointer(inboxList), row)
            let id = session.id
            let click = gtk_gesture_click_new()!
            onPressed(raw(click)) { [weak self] _, _, _ in self?.appState.focusSession(id) }
            gtk_widget_add_controller(item, click)
        }
    }

    private func stateDot(_ state: AttentionState) -> Widget {
        let dot = label("●", css: ["state-dot", "state-\(state.rawValue)"])
        gtk_widget_set_tooltip_text(dot, state.label)
        return dot
    }

    private func colorDot(_ color: SessionColor) -> Widget {
        label(color == .none ? "○" : "●", css: ["color-dot", "color-\(color.rawValue)"])
    }
}
