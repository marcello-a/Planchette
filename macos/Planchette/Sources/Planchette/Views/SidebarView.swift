import SwiftUI
import UniformTypeIdentifiers

struct SidebarView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.openWindow) private var openWindow
    @AppStorage("sidebarMinified") private var minified = false
    let windowID: UUID
    @State private var isDropTargeted = false
    @State private var hoveredGroup: UUID?
    /// Folder row under the pointer — it shows a "+" while hovered.
    @State private var hoveredFolder: UUID?
    /// Projects picked with ⌘/⇧-click, to act on together. Ephemeral by design —
    /// a batch is something you assemble, use and forget, not workspace state.
    @State private var multiSelection: Set<UUID> = []
    /// Row currently under the drag (folder id or project id).
    @State private var dropTarget: UUID?
    /// Where the drag under the pointer would land, updated as the pointer moves, and which
    /// row's delegate put it there — only that row may take it away again: the next row's
    /// "entered" can come before the last row's "exited".
    @State private var dropHover: DropHover?
    /// Row heights, so a drop knows which half of a row the pointer is in. A
    /// reference, not a value: only a drop reads them, and a write to a value in
    /// `@State` redrew the whole sidebar — every row reports its height when it
    /// appears and again whenever a line comes or goes.
    @State private var rowHeights = RowHeights()
    /// Projects whose terminal list is folded away. Ephemeral, like the
    /// multi-selection: a folder's state is worth persisting, a project you
    /// closed for a minute is not. Absent = expanded, which is the default the
    /// sidebar always had.
    @State private var collapsedGroups: Set<UUID> = []
    /// Peeking terminals you folded away on purpose, with the moment their
    /// state began. A terminal stays hidden while that moment holds; the next
    /// question or error is a new moment and peeks again.
    @State private var dismissedPeeks: [UUID: Date] = [:]

    /// The List's selection. One row selected means "show me this" — a project
    /// in the terminal area, a folder as its overview page. Several means a
    /// batch, and switching the main area to whatever was clicked last would
    /// just be noise.
    private var selectionBinding: Binding<Set<UUID>> {
        Binding(
            get: {
                if multiSelection.count > 1 { return multiSelection }
                guard let window = appState.window(for: windowID) else { return [] }
                // Nothing in the list is shown while the board is: a click on the project it
                // stood over must still be a change of selection, or it would not leave the board.
                if appState.todosEnabled && window.showsTodos { return [] }
                if let folderID = window.selectedFolderID { return [folderID] }
                if let id = window.selectedGroupID { return [id] }
                return []
            },
            set: { newValue in
                multiSelection = newValue
                guard newValue.count == 1, let id = newValue.first else { return }
                let isFolder = appState.window(for: windowID)?.folders.contains { $0.id == id } ?? false
                if isFolder {
                    appState.select(folder: id, inWindow: windowID)
                } else if let group = appState.groups.first(where: { $0.id == id }) {
                    // Selecting a project — by keyboard, or by a click anywhere
                    // in its block — opens its active tab, as it always did.
                    // Only a click on the project's own row opens the overview
                    // (the tap gesture on the row label) — and not even that for
                    // a project of one terminal, which opens the terminal.
                    appState.select(group: group, byHand: true)
                }
            }
        )
    }

    /// The projects a menu or a drag started on `group` should act on: the whole
    /// multi-selection when `group` is part of it, otherwise just `group`.
    private func actionTargets(_ group: SessionGroup) -> [UUID] {
        guard multiSelection.count > 1, multiSelection.contains(group.id) else { return [group.id] }
        // In sidebar order, so a batch keeps the order you see.
        let ordered = appState.window(for: windowID)?.groupIDs ?? []
        return ordered.filter { multiSelection.contains($0) }
    }

    var body: some View {
        let windowGroups = appState.window(for: windowID).map { appState.groups(inWindow: $0) } ?? []
        VStack(spacing: 0) {
            if minified {
                minifiedRail(windowGroups)
                    .transition(.opacity)
            } else {
                // Header sits in the body (below the toolbar), mirroring the
                // Notifications panel on the right — same font and insets.
                projectsHeader
                Divider()
                fullList(windowGroups)
                    .transition(.opacity)
            }
            SidebarBottomBar(windowID: windowID)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
        .animation(.easeInOut(duration: 0.25), value: minified)
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers)
        }
    }

    // MARK: Header

    /// Matches AttentionPanel's header (font + 12/10/6 insets) so the left and
    /// right panels line up exactly.
    private var projectsHeader: some View {
        // Collapse all / expand all: one button, whichever direction still has
        // work to do. "All collapsed" is the resolved state, so after a mixed
        // state the first click folds everything and the second opens it.
        let allIDs = appState.window(for: windowID)?.groupIDs ?? []
        let allCollapsed = !allIDs.isEmpty && Set(allIDs).isSubset(of: collapsedGroups)
        // With everything folded, terminals that need you still peek out. Then
        // the button folds those away too — "collapse" keeps meaning "hide
        // more" until nothing is left, and only then turns into "expand".
        let peeks = appState.groups.filter { allIDs.contains($0.id) }.flatMap(peeking)
        let expands = allCollapsed && peeks.isEmpty
        return HStack(spacing: 8) {
            Text(L10n.t(.projects)).font(.headline)
            Button {
                appState.promptNewProject(inWindow: windowID)
            } label: {
                Image(systemName: "plus")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(L10n.t(.newProjectHelp))
            Button {
                appState.promptNewFolder(inWindow: windowID)
            } label: {
                Image(systemName: "folder.badge.plus")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(L10n.t(.newFolderHelp))
            if !allIDs.isEmpty {
                Button {
                    if expands {
                        collapsedGroups.subtract(allIDs)
                        dismissedPeeks = [:]
                    } else {
                        collapsedGroups.formUnion(allIDs)
                        for session in peeks { dismissedPeeks[session.id] = session.stateSince }
                    }
                } label: {
                    Image(systemName: expands
                        ? "rectangle.expand.vertical" : "rectangle.compress.vertical")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(L10n.t(expands ? .expandAllProjects : .collapseAllProjects))
            }
            Spacer()
            Button { withAnimation(.easeInOut(duration: 0.25)) { minified = true } } label: {
                Image(systemName: "sidebar.leading")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(L10n.t(.minifySidebar))
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 6)
    }

    // MARK: Full list

    @ViewBuilder
    private func fullList(_ windowGroups: [SessionGroup]) -> some View {
        // Folders first, then the projects that are in none — those keep the
        // familiar favorites-before-the-rest order.
        let folders = appState.window(for: windowID)?.folders ?? []
        let loose = looseGroups(windowGroups)
        let favorites = loose.filter(\.favorite)
        let normal = loose.filter { !$0.favorite }
        List(selection: selectionBinding) {
            ForEach(folders) { folder in folderSection(folder) }
            ForEach(favorites) { group in projectRows(group, siblings: loose) }
                .onMove { moveGroups(favorites, other: normal, favoritesSection: true, from: $0, to: $1) }
            ForEach(normal) { group in projectRows(group, siblings: loose) }
                .onMove { moveGroups(normal, other: favorites, favoritesSection: false, from: $0, to: $1) }
            // The way back out of a folder. Shown whenever there is a folder to
            // come out of — a target that appears only mid-drag is a target you
            // have to discover by accident, and one that hides again on a
            // cancelled drag would have to be un-stuck by hand.
            if !folders.isEmpty {
                looseDropZone
            }
        }
        .listStyle(.sidebar)
        // Drop the translucent sidebar material so the panel is the same solid
        // background as the terminal and the Notifications panel.
        .scrollContentBackground(.hidden)
        .background(.background)
        .overlay {
            // Centered empty state — can't clip like an inset list row.
            if windowGroups.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "folder.badge.plus")
                        .font(.title2).foregroundStyle(.secondary)
                    Text(L10n.t(.noProjectsYet))
                        .font(.callout).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 20)
                .allowsHitTesting(false)
            }
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6]))
                    .background(Color.accentColor.opacity(0.08))
                    .overlay(
                        Label(L10n.t(.dropHint), systemImage: "folder.badge.plus")
                            .padding(8)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
                    )
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
    }

    // MARK: Dragging projects between folders

    private func dragPreview(for group: SessionGroup) -> some View {
        let ids = actionTargets(group)
        return Label(
            ids.count > 1 ? L10n.t(.selectedProjects, ids.count) : group.name,
            systemImage: ids.count > 1 ? "square.stack" : "folder")
            .padding(.horizontal, 8).padding(.vertical, 4)
    }

    /// Accept a project drag. `folderID` nil means the top level; `before` the
    /// row it was dropped on (the model rejects a drop on the dragged rows).
    @discardableResult
    private func acceptProjectDrop(_ ids: [UUID],
                                   toFolder folderID: UUID?, before: UUID?) -> Bool {
        guard !ids.isEmpty else { return false }
        appState.moveGroups(ids, toFolder: folderID, before: before, inWindow: windowID)
        dropTarget = nil
        return true
    }

    /// Highlight for the row a drag is hovering over.
    private func dropHighlight(_ id: UUID) -> some View {
        RoundedRectangle(cornerRadius: 5)
            .strokeBorder(Color.accentColor, lineWidth: dropTarget == id ? 2 : 0)
    }

    /// The mark of a drag in progress, and the row whose delegate set it.
    struct DropHover: Equatable {
        let slot: SidebarDropSlot
        let owner: UUID
    }

    private var dropSlot: SidebarDropSlot? { dropHover?.slot }

    /// The `mark` a row's delegate is given: it sets the mark, and takes away only its own.
    private func mark(from owner: UUID) -> (SidebarDropSlot?) -> Void {
        { slot in
            let new = slot.map { DropHover(slot: $0, owner: owner) }
            if new == nil, dropHover?.owner != owner { return }
            if dropHover != new { dropHover = new }
        }
    }

    /// Insert a dragged batch next to `target`. `below` picks the gap under the
    /// row rather than the one above it, which is the only way to reach the last
    /// place in a folder — and the reason dropping is positional at all.
    private func dropNext(to target: SessionGroup, below: Bool,
                          ids: [UUID], siblings: [SessionGroup]) {
        let folderID = appState.window(for: windowID)?.folder(of: target.id)?.id
        // Landing "below X" is the same move as "before whatever follows X";
        // nothing following means the end of that list.
        var before: UUID? = target.id
        if below {
            let rest = siblings.drop { $0.id != target.id }.dropFirst()
            before = rest.first { !ids.contains($0.id) }?.id
        }
        appState.moveGroups(ids, toFolder: folderID, before: before, inWindow: windowID)
        dropHover = nil
        dropTarget = nil
    }

    /// The projects listed beside `group`: its folder's, or the loose ones of this window.
    private func siblings(of group: SessionGroup) -> [SessionGroup] {
        let window = appState.window(for: windowID)
        return window?.folder(of: group.id).map { appState.groups(inFolder: $0) }
            ?? looseGroups(appState.groups(inWindow: window ?? WindowModel(id: windowID)))
    }

    /// Whether rows stand under a project's own row: its terminals while it is open, the ones
    /// peeking out while it is folded. A merged or an empty project has none.
    private func hasRowsUnder(_ group: SessionGroup) -> Bool {
        let count = group.sessionIDs.count
        if count == 0 || appState.sidebarDetails.merges(terminalCount: count) { return false }
        return !collapsedGroups.contains(group.id) || !peeking(group).isEmpty
    }

    /// Where a drag over a project row lands: a terminal goes into the project, as its last tab
    /// (the row is outlined); projects land above or below it. A folder is refused, and so is a
    /// project dropped on itself.
    private func slot(_ item: SidebarDragItem, onProject group: SessionGroup, lowerHalf: Bool) -> SidebarDropSlot? {
        switch item {
        case .terminal:
            return SidebarDropSlot(rowID: group.id, place: .into)
        case .projects(let ids):
            guard !ids.contains(group.id) else { return nil }
            return SidebarDropRules.projectSlot(over: group.id, lowerHalf: lowerHalf,
                                                hasRowsUnder: hasRowsUnder(group))
        case .folder:
            return nil
        }
    }

    private func drop(_ item: SidebarDragItem, onProject group: SessionGroup, at slot: SidebarDropSlot,
                      siblings: [SessionGroup]) {
        switch item {
        case .projects(let ids): dropNext(to: group, below: slot.place == .below, ids: ids, siblings: siblings)
        case .terminal(let id): appState.placeTerminal(id, inProject: group.id, before: nil)
        case .folder: break
        }
        dropHover = nil
        dropTarget = nil
    }

    /// Where a drag over a folder row lands: projects go into it (the row is outlined), a folder
    /// above or below it. A terminal belongs in a project, not a folder: refused.
    private func slot(_ item: SidebarDragItem, onFolder folder: ProjectFolder, lowerHalf: Bool) -> SidebarDropSlot? {
        switch item {
        case .projects: return SidebarDropSlot(rowID: folder.id, place: .into)
        case .folder(let id): return id == folder.id ? nil : SidebarDropSlot(rowID: folder.id, place: lowerHalf ? .below : .above)
        case .terminal: return nil
        }
    }

    private func drop(_ item: SidebarDragItem, onFolder folder: ProjectFolder, at slot: SidebarDropSlot) {
        switch item {
        case .projects(let ids):
            acceptProjectDrop(ids, toFolder: folder.id, before: nil)
        case .folder(let id):
            let folders = appState.window(for: windowID)?.folders ?? []
            var before: UUID? = folder.id
            if slot.place == .below {
                // "Below this one" is "before whatever follows it"; nothing following is the end.
                before = folders.drop { $0.id != folder.id }.dropFirst().first { $0.id != id }?.id
            }
            appState.moveFolder(id, before: before, inWindow: windowID)
        case .terminal:
            break
        }
        dropHover = nil
        dropTarget = nil
    }

    /// Where a drag over a terminal row lands: a terminal between this terminal's tab and its
    /// neighbour (`SidebarDropRules.terminalSlot`) — from this project or another one; projects
    /// after its project, so the line stands below the project's last row (`lastRowID`).
    private func slot(_ item: SidebarDragItem, onTerminal session: TerminalSession, lowerHalf: Bool,
                      lastRowID: UUID) -> SidebarDropSlot? {
        guard let group = appState.groups.first(where: { $0.id == session.groupID }) else { return nil }
        switch item {
        case .terminal:
            return SidebarDropRules.terminalSlot(over: session.id, lowerHalf: lowerHalf, strip: appState.tabs(of: group))
        case .projects(let ids):
            guard !ids.contains(group.id) else { return nil }
            return SidebarDropSlot(rowID: lastRowID, place: .below)
        case .folder:
            return nil
        }
    }

    private func drop(_ item: SidebarDragItem, onTerminal session: TerminalSession, at slot: SidebarDropSlot) {
        guard let group = appState.groups.first(where: { $0.id == session.groupID }) else { return }
        switch item {
        case .terminal(let id):
            let before = SidebarDropRules.landing(at: slot, dragged: id, strip: appState.tabs(of: group))
            appState.placeTerminal(id, inProject: group.id, before: before)
        case .projects(let ids):
            dropNext(to: group, below: true, ids: ids, siblings: siblings(of: group))
        case .folder:
            break
        }
        dropHover = nil
        dropTarget = nil
    }

    /// The line drawn in the gap a drop would land in.
    @ViewBuilder
    private func folderInsertionLine(_ folder: ProjectFolder) -> some View {
        insertionLine(folder.id)
    }

    /// The mark of a drop on this row: a line in the gap above or below it, or the row outlined
    /// when the drop goes into it.
    @ViewBuilder
    private func insertionLine(_ id: UUID) -> some View {
        if let slot = dropSlot, slot.rowID == id {
            switch slot.place {
            case .above:
                VStack(spacing: 0) { line; Spacer(minLength: 0) }
            case .below:
                VStack(spacing: 0) { Spacer(minLength: 0); line }
            case .into:
                RoundedRectangle(cornerRadius: 5).strokeBorder(Color.accentColor, lineWidth: 2)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color.accentColor.opacity(0.12)))
            }
        }
    }

    private var line: some View {
        Capsule().fill(Color.accentColor).frame(height: 2)
    }

    /// Drop a project here to take it out of its folder. Deliberately quiet
    /// until a drag is actually over it.
    private var looseDropZone: some View {
        let active = dropTarget == Self.looseZoneID
        return HStack(spacing: 6) {
            Image(systemName: "tray").font(.caption2)
            Text(L10n.t(.noFolder)).font(.caption2)
            Spacer()
        }
        .foregroundStyle(active ? Color.accentColor : Color.secondary.opacity(0.55))
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .overlay(
            RoundedRectangle(cornerRadius: 5)
                .strokeBorder(
                    active ? Color.accentColor : Color.clear,
                    style: StrokeStyle(lineWidth: 1.5, dash: [3]))
        )
        .dropDestination(for: SidebarDragItem.self) { items, _ in
            guard case .projects(let ids)? = items.first else { return false }
            return acceptProjectDrop(ids, toFolder: nil, before: nil)
        } isTargeted: { setDropTarget(Self.looseZoneID, over: $0) }
    }

    /// Stable id for the "no folder" zone — it is a drop target, not a project.
    private static let looseZoneID = UUID(uuidString: "00000000-0000-0000-0000-00000000d403")!

    /// Track which row a drag is over, for the highlight.
    private func setDropTarget(_ id: UUID, over: Bool) {
        if over { dropTarget = id } else if dropTarget == id { dropTarget = nil }
    }

    /// The window's projects that sit in no folder, in the window's order.
    private func looseGroups(_ windowGroups: [SessionGroup]) -> [SessionGroup] {
        guard let window = appState.window(for: windowID) else { return windowGroups }
        let looseIDs = Set(window.looseGroupIDs)
        return windowGroups.filter { looseIDs.contains($0.id) }
    }

    /// Reorder within a section (favorites or normal) and write the combined
    /// order back to the window — favorites always stored first. Projects
    /// inside folders keep their place: their order lives in the folder, and
    /// dropping them from `groupIDs` here would take them out of the window.
    private func moveGroups(_ section: [SessionGroup], other: [SessionGroup],
                            favoritesSection: Bool, from: IndexSet, to: Int) {
        var moved = section
        moved.move(fromOffsets: from, toOffset: to)
        let ordered = favoritesSection ? moved + other : other + moved
        appState.updateWindow(windowID) { window in
            let filed = window.folders.flatMap(\.groupIDs)
            window.groupIDs = filed + ordered.map(\.id)
        }
    }

    // MARK: Folders

    private func folderSection(_ folder: ProjectFolder) -> some View {
        let projects = appState.groups(inFolder: folder)
        // A selected folder shows its overview; what belongs to it lights up with it.
        let window = appState.window(for: windowID)
        let selected = window?.selectedFolderID == folder.id
        // Its line is in focus while it is selected or holds the project you are in.
        let focused = selected || (window?.selectedFolderID == nil
            && projects.contains { $0.id == window?.selectedGroupID })
        return DisclosureGroup(isExpanded: expansion(of: folder)) {
            ForEach(Array(projects.enumerated()), id: \.element.id) { index, group in
                projectRows(group, siblings: projects,
                            inFolder: FolderPlace(color: folder.color, index: index, count: projects.count,
                                                  highlighted: selected, focused: focused))
            }
                .onMove { from, to in
                    var ids = projects.map(\.id)
                    ids.move(fromOffsets: from, toOffset: to)
                    appState.updateFolder(folder.id, inWindow: windowID) { $0.groupIDs = ids }
                }
        } label: {
            folderLabel(folder, projects: projects)
                // On the label: an overlay or a background on the DisclosureGroup would be
                // drawn on every row of the folder.
                .background(GeometryReader { geo in
                    Color.clear.onAppear { rowHeights[folder.id] = geo.size.height }
                        .onChange(of: geo.size.height) { _, new in rowHeights[folder.id] = new }
                })
                .overlay(folderInsertionLine(folder))
        }
        // The folder's line begins under its arrow — on its own row only: every project row in
        // it sets its own background, which wins over this one.
        .listRowBackground(TreeLinesSlice(lines: projects.isEmpty || folder.collapsed ? [] : [
            TreeLines.Line(column: .folder, kind: .start, color: folder.color, focused: focused),
        ]))
        // Selecting the folder row shows its overview in the main area: what is
        // in this box, what each project is doing, what it reported last.
        .tag(folder.id)
        // On the row, not the label — see groupRow. Every row inside the folder sets its own
        // drag and its own target, which win over these.
        .draggable(DragInFlight.begin(.folder(folder.id))) {
            Label(folder.name, systemImage: "folder").padding(.horizontal, 8).padding(.vertical, 4)
        }
        .onDrop(
            of: [.json],
            delegate: SidebarDropDelegate(
                height: { rowHeights[folder.id] ?? 26 },
                resolve: { item, lower in slot(item, onFolder: folder, lowerHalf: lower) },
                mark: mark(from: folder.id),
                perform: { item, slot in drop(item, onFolder: folder, at: slot) }))
    }

    /// A folder's open/closed state lives in the model, so it survives a
    /// restart like everything else in the sidebar.
    private func expansion(of folder: ProjectFolder) -> Binding<Bool> {
        Binding(
            get: { !folder.collapsed },
            set: { open in
                appState.updateFolder(folder.id, inWindow: windowID) { $0.collapsed = !open }
            }
        )
    }

    private func folderLabel(_ folder: ProjectFolder, projects: [SessionGroup]) -> some View {
        let sessions = projects.flatMap { appState.sessions(in: $0) }
        return HStack(spacing: 6) {
            Image(systemName: "folder.fill")
                .font(.caption)
                .foregroundStyle(folder.color.color ?? .secondary)
            Text(folder.name).fontWeight(.semibold)
            // How many projects it holds — only while it is closed: open, they stand under it,
            // and a grey number beside the coloured counts read as one of them.
            if folder.collapsed {
                Text("\(projects.count)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            // On hover the folder offers the one thing you want from it while
            // pointing at it: another project *in here*. It replaces the counts
            // rather than sitting next to them, so the row never gets wider.
            if hoveredFolder == folder.id {
                Button {
                    appState.promptNewProject(inWindow: windowID, intoFolder: folder.id)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(L10n.t(.newProjectInFolder, folder.name))
            } else {
                attentionSummary(sessions)
            }
        }
        .contentShape(Rectangle())
        // A coloured folder carries its colour on the row itself, always — the
        // same tint as its overview header, so the colour is not something you
        // only see after opening it.
        .padding(.horizontal, 4).padding(.vertical, 2)
        .background(folder.color.color?.opacity(0.14) ?? Color.clear,
                    in: RoundedRectangle(cornerRadius: 5))
        .onHover { hoveredFolder = $0 ? folder.id : (hoveredFolder == folder.id ? nil : hoveredFolder) }
        .overlay(dropHighlight(folder.id))
        // Both things this row does: click opens the overview, a drag files
        // projects into it.
        .help("\(L10n.t(.folderOverviewHelp))\n\(L10n.t(.dropIntoFolder, folder.name))")
        .contextMenu {
            Button(L10n.t(.rename)) { renameFolder(folder) }
            colorPicker(current: folder.color) { color in
                Telemetry.count(.colorSet); appState.updateFolder(folder.id, inWindow: windowID) { $0.color = color }
            }
            Divider()
            Button(L10n.t(.dissolveFolder)) { appState.removeFolder(folder.id, inWindow: windowID) }
                .help(L10n.t(.dissolveFolderHelp))
        }
    }

    private func renameFolder(_ folder: ProjectFolder) {
        appState.promptText(title: L10n.t(.renameFolder), value: folder.name) { name in
            guard !name.isEmpty else { return }
            appState.updateFolder(folder.id, inWindow: windowID) { $0.name = name }
        }
    }

    /// "Move to folder ▸" — the way a project changes box (drag-and-drop across
    /// List sections isn't reliable enough to be the only route).
    @ViewBuilder
    private func folderPicker(for group: SessionGroup) -> some View {
        let window = appState.window(for: windowID)
        let current = window?.folder(of: group.id)
        Menu(L10n.t(.moveToFolder)) {
            ForEach(window?.folders ?? []) { folder in
                Button {
                    appState.moveGroup(group.id, toFolder: folder.id, inWindow: windowID)
                } label: {
                    HStack {
                        Text(folder.name)
                        if folder.id == current?.id { Image(systemName: "checkmark") }
                    }
                }
            }
            Divider()
            Button(L10n.t(.newFolder)) {
                appState.promptNewFolder(inWindow: windowID, containing: group.id)
            }
            if current != nil {
                Button(L10n.t(.noFolder)) {
                    appState.moveGroup(group.id, toFolder: nil, inWindow: windowID)
                }
            }
        }
        .help(L10n.t(.newFolderHelp))
    }

    // MARK: Minified rail

    private static let railWidth: CGFloat = 60
    private static let railTile: CGFloat = 38

    @ViewBuilder
    private func minifiedRail(_ windowGroups: [SessionGroup]) -> some View {
        VStack(spacing: 0) {
            // Expand control, aligned to the same height as the full header.
            Button { withAnimation(.easeInOut(duration: 0.25)) { minified = false } } label: {
                Image(systemName: "sidebar.leading")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: Self.railTile, height: 28)
            }
            .buttonStyle(.plain)
            .help(L10n.t(.expandSidebar))
            .padding(.top, 6)
            .padding(.bottom, 4)

            Divider().frame(width: Self.railTile)

            ScrollView {
                VStack(spacing: 10) {
                    ForEach(windowGroups) { group in
                        minifiedProjectItem(group)
                    }
                    Button {
                        appState.promptNewProject(inWindow: windowID)
                    } label: {
                        RoundedRectangle(cornerRadius: 9)
                            .strokeBorder(Color.secondary.opacity(0.4),
                                          style: StrokeStyle(lineWidth: 1.2, dash: [3]))
                            .frame(width: Self.railTile, height: Self.railTile)
                            .overlay(Image(systemName: "plus").foregroundStyle(.secondary))
                    }
                    .buttonStyle(.plain)
                    .help(L10n.t(.newProjectHelp))
                }
                .frame(maxWidth: .infinity)   // center tiles in the rail
                .padding(.vertical, 10)
            }
            Spacer(minLength: 0)
        }
        .frame(width: Self.railWidth)
    }

    /// The tile of a collapsed project: its color, as a gradient unless the color is turned off
    /// (Settings → General → Project color). A project without a color is a neutral gray.
    private func railFill(_ chosen: Color?) -> AnyShapeStyle {
        guard let chosen else { return AnyShapeStyle(Color.secondary.opacity(0.22)) }
        guard appState.projectColor.showsLabel else { return AnyShapeStyle(chosen) }
        return AnyShapeStyle(LinearGradient(
            colors: [chosen.opacity(0.95), chosen.opacity(0.6)],
            startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    /// A single project tile in the minified rail: initial + color, with a
    /// status dot when any of its terminals needs attention.
    private func minifiedProjectItem(_ group: SessionGroup) -> some View {
        let isSelected = appState.window(for: windowID)?.selectedGroupID == group.id
        let sessions = appState.sessions(in: group)
        // A snoozed terminal keeps its state but stops asking for attention.
        let states = sessions.filter { !appState.isMuted($0) }.map(\.state)
        let badge: AttentionState? = states.contains(.error) ? .error
            : (states.contains(.waiting) ? .waiting : nil)
        let initial = String(group.name.prefix(1)).uppercased()
        let chosen = group.color.color
        return Button {
            if let active = sessions.first(where: { $0.id == group.activeSessionID }) ?? sessions.first {
                appState.select(session: active, byHand: true)
            } else {
                appState.updateWindow(windowID) { $0.selectGroup(group.id) }
            }
        } label: {
            RoundedRectangle(cornerRadius: 9)
                .fill(railFill(chosen))
                .frame(width: Self.railTile, height: Self.railTile)
                .overlay(
                    Text(initial)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(chosen != nil ? .white : .primary)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9)
                        .strokeBorder(Color.accentColor, lineWidth: isSelected ? 2.5 : 0)
                )
                .overlay(alignment: .topTrailing) {
                    if let badge {
                        // The same sprite as everywhere else, on a plain plate:
                        // a ring drawn around pixel art fights the pixels.
                        StateIcon(state: badge, size: 12)
                            .padding(2)
                            .background(Color(nsColor: .windowBackgroundColor).opacity(0.9),
                                        in: RoundedRectangle(cornerRadius: 3))
                            .padding(2)
                    }
                }
        }
        .buttonStyle(.plain)
        .help(group.name)
    }

    /// Accept folders dropped from Finder (or a terminal's proxy icon) and open
    /// a terminal in each. A live terminal window can't be adopted across apps,
    /// but dropping its folder brings that workspace into Planchette.
    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        var handledAny = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            handledAny = true
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                let path = url.path
                DispatchQueue.main.async {
                    appState.openTerminals(inDirectories: [resolveDirectory(path)], windowID: windowID)
                }
            }
        }
        return handledAny
    }

    /// If a file was dropped, use its containing folder.
    private func resolveDirectory(_ path: String) -> String {
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
            return path
        }
        return (path as NSString).deletingLastPathComponent
    }

    /// A project and whatever has to be visible under it: the row itself, plus
    /// the terminals that peek out of it while it is folded away.
    /// Where a project stands in its folder — for the folder's tree line.
    struct FolderPlace {
        var color: SessionColor
        var index: Int
        var count: Int
        /// The folder is selected (its overview is open): every row in it is washed in its colour.
        var highlighted = false
        /// The folder is selected or holds the selected project: its line is drawn in full.
        var focused = false

        /// `merged`: the project row is a project of one terminal, whose first line stands lower.
        func line(isProjectRow: Bool, merged: Bool = false) -> [TreeLines.Line] {
            TreeLines.folderLine(index: index, of: count, isProjectRow: isProjectRow)
                .map { [TreeLines.Line(column: .folder, kind: $0, color: color, focused: focused,
                                       stubY: merged ? TreeLines.mergedStubY : TreeLines.stubY)] } ?? []
        }
    }

    @ViewBuilder
    private func projectRows(_ group: SessionGroup, siblings: [SessionGroup],
                             inFolder folder: FolderPlace? = nil) -> some View {
        groupRow(group, siblings: siblings, inFolder: folder)
        let peeks = peeking(group)
        ForEach(Array(peeks.enumerated()), id: \.element.id) { index, session in
            sessionRow(session,
                       isActive: false,
                       showBranch: appState.sharedBranch(of: group) == nil,
                       lastRowID: peeks.last?.id)
                // A row beside the folded project, not inside it: it starts one step in, where the
                // terminals of an open project stand, so the project's line ends at its icon.
                .padding(.leading, Self.disclosureIndent)
                // The folder's line passes by; the project's line reaches what stands under it.
                .listRowBackground(TreeRowBackground(folder: folder, lines: (folder?.line(isProjectRow: false) ?? []) + [
                    TreeLines.Line(column: .project, kind: TreeLines.projectLine(index: index, of: peeks.count),
                                   color: group.color, focused: isFocused(group)),
                ]))
        }
    }

    /// What a folded project cannot hide: the terminals asking for you — a
    /// question or an error — that you have not looked at yet. They stand under
    /// the closed project row and go away by themselves the moment the terminal
    /// is read, so folding a project stays a way to get space, never a way to
    /// lose a prompt. An expanded project already shows everything, and a parked
    /// or snoozed one is silent on purpose (`AppState.isMuted`).
    private func peeking(_ group: SessionGroup) -> [TerminalSession] {
        guard collapsedGroups.contains(group.id) else { return [] }
        let sessions = appState.sessions(in: group)
        // A merged row cannot fold: its one terminal is on it already. A fold left over from
        // when it had two must not stand a second copy of the terminal under it.
        guard !appState.sidebarDetails.merges(terminalCount: sessions.count) else { return [] }
        // Main terminals always; the questions and errors only while the peek is on — whoever
        // folds projects to get space can turn that off (`peekCollapsedProjects`).
        return CollapsedProject.visible(
            sessions, peekAttention: appState.peekCollapsedProjects,
            isMuted: { appState.isMuted($0) }, dismissed: dismissedPeeks)
    }

    /// A project's open/closed state. Not persisted (see `collapsedGroups`).
    private func expansion(of group: SessionGroup) -> Binding<Bool> {
        Binding(
            get: { !collapsedGroups.contains(group.id) },
            set: { open in
                if open {
                    collapsedGroups.remove(group.id)
                } else {
                    collapsedGroups.insert(group.id)
                }
            }
        )
    }

    /// A project row. `siblings` is the list it is displayed in (a folder's
    /// projects, or the loose ones), which is what "the gap below this row"
    /// resolves against.
    private func groupRow(_ group: SessionGroup, siblings: [SessionGroup] = [],
                          inFolder folder: FolderPlace? = nil) -> some View {
        let sessions = appState.sessions(in: group)
        return Group {
            // A project of one terminal is one row (Settings → Project panel → Layout): the
            // project row and the terminal row said the same thing twice.
            if appState.sidebarDetails.merges(terminalCount: sessions.count), let session = sessions.first {
                dropMarked(group.id, mergedRow(group, session: session, inFolder: folder != nil))
                    .tag(group.id)
                    .listRowBackground(TreeRowBackground(folder: folder,
                                                         lines: folder?.line(isProjectRow: true, merged: true) ?? []))
            } else if sessions.isEmpty {
                // A project without terminals is a plain row, not a disclosure group with
                // nothing in it: there is nothing to unfold, and a plain row is a drop target
                // you can always hit — a terminal dragged onto an empty project went nowhere.
                dropMarked(group.id, projectLabel(group, shared: nil))
                    .tag(group.id)
                    .listRowBackground(TreeRowBackground(folder: folder, lines: folder?.line(isProjectRow: true) ?? []))
            } else {
                projectGroup(group, sessions: sessions, inFolder: folder)
            }
        }
        // The tag sits on the project's own row (the merged row above, the label in
        // `projectGroup`), not here: on the whole group it reached every terminal row, and the
        // selection painted the project and all its terminals as one grey block.
        // Drag and drop belong on the ROW, not on the label inside it: a
        // DisclosureGroup's label never sees the drag gesture. And it has to be
        // `draggable`, not `onDrag` — the latter swallows the click that selects
        // the row, so a project could be dragged but no longer opened.
        // Drag a project — or the whole selection — onto a folder to file it,
        // or onto another project to land next to it in that project's folder.
        .draggable(DragInFlight.begin(.projects(actionTargets(group)))) { dragPreview(for: group) }
        // The measure and the mark are on the project's own row (`dropMarked`), not here: on a
        // DisclosureGroup they reached every terminal row of it, which drew the line under
        // each of them and measured the wrong row.
        .onDrop(
            of: [.json],
            delegate: SidebarDropDelegate(
                height: { rowHeights[group.id] ?? 24 },
                resolve: { item, lower in slot(item, onProject: group, lowerHalf: lower) },
                mark: mark(from: group.id),
                perform: { item, slot in drop(item, onProject: group, at: slot, siblings: siblings) }))
    }

    /// A row a drop is aimed at: measured, so the delegate can tell the upper half of the row from
    /// the lower one — that split is what makes a drop land in a chosen gap — and carrying the
    /// mark of the drop. Only on the row itself: on a DisclosureGroup both reach every row of it.
    private func dropMarked(_ id: UUID, _ row: some View) -> some View {
        row
            .background(
                GeometryReader { geo in
                    Color.clear.onAppear { rowHeights[id] = geo.size.height }
                        .onChange(of: geo.size.height) { _, new in rowHeights[id] = new }
                }
            )
            .overlay(insertionLine(id))
    }

    /// Whether this window shows the project's terminals right now. Only the terminal actually
    /// on screen is marked: the mark answers "which one am I looking at", so exactly one row in
    /// the whole sidebar may carry it — the active terminal of the project this window shows,
    /// in cluster mode the focused pane, since that is the same id. A project you are not in
    /// has no visible terminal, and neither has a window showing a folder overview.
    private func showsTerminals(of group: SessionGroup) -> Bool {
        appState.window(for: windowID).map { window in
            window.selectedFolderID == nil && !window.showsProjectOverview && !(appState.todosEnabled && window.showsTodos)
                && window.selectedGroupID == group.id
        } ?? false
    }

    /// How far a disclosure row's label sits right of a plain row's start: the arrow's column.
    static let disclosureIndent: CGFloat = 17
    /// How far a top-level project of one terminal is pulled left: its box then keeps 6 points to
    /// the List's selection on the left, as it does on the right. Measured on the rendered sidebar.
    static let topLevelMergedPull: CGFloat = 9

    /// The project you are in: its tree line is drawn in full.
    private func isFocused(_ group: SessionGroup) -> Bool {
        guard let window = appState.window(for: windowID) else { return false }
        return window.selectedFolderID == nil && window.selectedGroupID == group.id
    }

    /// A project and its one terminal as one row. A click opens the terminal, a drag moves the
    /// project, the active terminal is outlined in its state colour — what the two rows did.
    private func mergedRow(_ group: SessionGroup, session: TerminalSession, inFolder: Bool) -> some View {
        let isActive = showsTerminals(of: group) && session.id == group.activeSessionID
        var facts = MergedRowFacts(group: group, session: session, state: appState)
        // The project's colour as the dot when the terminal has none of its own: the wash
        // behind the row can be switched off (Settings → General → Project color).
        if facts.color == .none { facts.color = group.color }
        return MergedProjectRow(facts: facts, details: appState.sidebarDetails,
                                onRemoveTag: { appState.removeTag($0, from: session.id) }) {
            ColorDotOrClose(color: facts.color, hovered: hoveredGroup == group.id) { confirmClose(group) }
        }
        .padding(.horizontal, 4).padding(.vertical, 3)
        .background(ProjectGradient(color: group.color, look: appState.projectColor)
            .clipShape(RoundedRectangle(cornerRadius: 5)))
        .overlay(
            RoundedRectangle(cornerRadius: 5)
                .strokeBorder(isActive ? session.state.tint : .clear, lineWidth: 1.5)
        )
        // A plain row starts where a project's NAME starts, one step right of its disclosure
        // arrow — which read as a terminal of the project above. Pulled into the arrow's
        // column, it stands beside the other projects, the sprite where their arrow is.
        // At the top level that column lies left of the List's selection, so the box stuck out
        // of it on the left and stopped short on the right: there it is pulled only so far that
        // it keeps the same margin to the selection on both sides.
        .padding(.leading, inFolder ? -Self.disclosureIndent : -Self.topLevelMergedPull)
        .contentShape(Rectangle())
        // As on a project row: the List reports only a change of selection, so a click on the
        // project you are in would do nothing without this. It opens the one terminal.
        .simultaneousGesture(TapGesture().onEnded {
            guard !NSEvent.modifierFlags.contains(.command),
                  !NSEvent.modifierFlags.contains(.shift) else { return }
            DispatchQueue.main.async {
                appState.openProject(group, inWindow: windowID)
            }
        })
        .onHover { hoveredGroup = $0 ? group.id : (hoveredGroup == group.id ? nil : hoveredGroup) }
        .overlay(dropHighlight(group.id))
        .help(sessionTooltip(session))
        .contextMenu { mergedMenu(group, session: session) }
    }

    /// One menu for the merged row: the terminal's attention and marks first, then what the
    /// project is and where it lives, closing alone at the end. A selection of several
    /// projects gets the batch menu, as on any project row.
    @ViewBuilder
    private func mergedMenu(_ group: SessionGroup, session: TerminalSession) -> some View {
        if actionTargets(group).count > 1 {
            groupMenu(group)
        } else {
            SessionAttentionMenu(session: session)
            Button(group.active ? L10n.t(.markProjectInactive) : L10n.t(.markProjectActive)) {
                appState.setActive(!group.active, forGroups: [group.id])
            }
            .help(L10n.t(.markProjectActiveHelp))
            Divider()
            TagMenu(session: session)
            Divider()
            Button(group.favorite ? L10n.t(.unmakeFavorite) : L10n.t(.makeFavorite)) {
                appState.updateGroup(group.id) { $0.favorite.toggle() }
            }
            .help(L10n.t(.favoriteHelp))
            Button(L10n.t(.rename)) { rename(group: group) }
            colorPicker(current: group.color) { color in
                Telemetry.count(.colorSet); appState.updateGroup(group.id) { $0.color = color }
            }
            Button(L10n.t(.startupCommand)) { appState.promptStartupCommand(session: session) }
                .help(L10n.t(.startupCommandHelp))
            Divider()
            folderPicker(for: group)
            Button(L10n.t(.moveToNewWindow)) {
                openWindow(value: appState.moveGroupToNewWindow(group.id))
            }
            .help(L10n.t(.moveToNewWindowHelp))
            Divider()
            Button(L10n.t(.closeProject), role: .destructive) { confirmClose(group) }
        }
    }

    /// A project of several terminals: the project row, and its terminals under it.
    private func projectGroup(_ group: SessionGroup, sessions: [TerminalSession],
                              inFolder folder: FolderPlace?) -> some View {
        // The branch sits on the project row while every terminal of it is on
        // that branch, and moves into the terminal rows as soon as they differ —
        // it is stated once, where it is true.
        let shared = appState.sharedBranch(of: group)
        let visible = showsTerminals(of: group)
        return DisclosureGroup(isExpanded: expansion(of: group)) {
            ForEach(Array(sessions.enumerated()), id: \.element.id) { row, session in
                sessionRow(session,
                           isActive: visible && session.id == group.activeSessionID,
                           showBranch: shared == nil,
                           lastRowID: sessions.last?.id)
                    // An open project carries its color down over its terminals: one soft wash for
                    // all of them, each row painting its own part of it (see `ProjectWash`). It
                    // belongs on the row — a background on the DisclosureGroup is given to every row
                    // of it and comes out as a band per terminal. A closed project has no rows, so
                    // it is its label alone.
                    // The folder's line passes by, the project's own line reaches this terminal.
                    .listRowBackground(TreeRowBackground(folder: folder, lines: (folder?.line(isProjectRow: false) ?? []) + [
                        TreeLines.Line(column: .project,
                                       kind: TreeLines.projectLine(index: row, of: sessions.count),
                                       color: group.color, focused: isFocused(group)),
                    ]) {
                        ProjectGradient(
                            color: group.color, look: appState.projectColor, shape: .body(row: row, of: sessions.count))
                    })
            }
        } label: {
            dropMarked(group.id, projectLabel(group, shared: shared))
                .tag(group.id)
        }
        // The folder's stub to this project. A background on a DisclosureGroup reaches every
        // row of it, but its terminals set their own above, so this one is the label's alone.
        .listRowBackground(TreeRowBackground(folder: folder, lines: (folder?.line(isProjectRow: true) ?? [])
            // The project's line starts under its arrow while anything stands under it: its
            // terminals when open, its main terminals and peeks when folded.
            + ((collapsedGroups.contains(group.id) ? peeking(group).isEmpty : sessions.isEmpty) ? [] : [
                TreeLines.Line(column: .project, kind: .start, color: group.color, focused: isFocused(group)),
            ])))
    }

    /// A project's own row: its name and marks, its colour, a click that opens it, its menu.
    /// The label of an open project, and the whole row of an empty one.
    private func projectLabel(_ group: SessionGroup, shared: String?) -> some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    // A parked project reads dimmed and carries the pause
                    // glyph: it still holds its terminals, it just has
                    // nothing to say (see `AppState.isMuted`).
                    Text(group.name)
                        .fontWeight(group.favorite ? .semibold : .regular)
                        .foregroundStyle(group.active ? .primary : .secondary)
                    if group.favorite {
                        PixelIcon(sprite: PixelSprites.star, size: 11, tint: .yellow)
                    }
                    if !group.active {
                        Image(systemName: "pause.circle")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .help(L10n.t(.inactiveProject))
                    }
                    if appState.shows(.snooze), let until = group.snoozedUntil, until > Date() {
                        SnoozeBadge(until: until)
                    }
                }
                if let shared {
                    branchLine(shared, pr: appState.sharedPullRequest(of: group))
                }
            }
            Spacer()
            if appState.shows(.attentionCounts) {
                attentionSummary(group)
            }
            // The colour at the right end, turning into the close button on hover — the
            // badges stay readable while you reach for it.
            ColorDotOrClose(color: group.color, hovered: hoveredGroup == group.id) { confirmClose(group) }
        }
        // The project's color: the same wash the project's header has in the main area, so the
        // two read as one thing. A project without a color has none.
        .padding(.horizontal, 4).padding(.vertical, 2)
        .background(ProjectGradient(color: group.color, look: appState.projectColor)
            .clipShape(RoundedRectangle(cornerRadius: 5)))
        .contentShape(Rectangle())
        // The List only reports a *change* of selection, so a click on the
        // project you are already in (looking at one of its terminals)
        // would do nothing without this.
        //
        // The overview is set on the next turn of the run loop, so it lands
        // after the selection change above (which opens the active tab)
        // whichever of the two the List delivers first. A project of one
        // terminal has no overview worth a stop: the click opens the terminal.
        .simultaneousGesture(TapGesture().onEnded {
            guard !NSEvent.modifierFlags.contains(.command),
                  !NSEvent.modifierFlags.contains(.shift) else { return }
            DispatchQueue.main.async {
                appState.openProject(group, inWindow: windowID)
            }
        })
        .onHover { hoveredGroup = $0 ? group.id : (hoveredGroup == group.id ? nil : hoveredGroup) }
        .overlay(dropHighlight(group.id))
        .contextMenu { groupMenu(group) }
    }

    /// The project context menu. With several projects selected it acts on all
    /// of them — a batch you assembled by ⌘-clicking should not silently apply
    /// to one row.
    @ViewBuilder
    private func groupMenu(_ group: SessionGroup) -> some View {
        let targets = actionTargets(group)
        if targets.count > 1 {
            // Same four groups as the single-project menu, so a batch reads like
            // one project acted on many times. Both directions of a toggle are
            // spelled out: a batch can be mixed, and "toggle each" would leave it
            // mixed the other way round.
            Text(L10n.t(.selectedProjects, targets.count))
            Divider()
            Button(L10n.t(.markProjectsFree, targets.count)) { appState.markGroupsReady(targets) }
            Menu(L10n.t(.remindMe)) {
                ForEach(SnoozeOption.allCases) { option in
                    Button(L10n.t(option.labelKey)) {
                        appState.snooze(groups: targets, until: option.date(from: Date()))
                    }
                }
            }
            .help(L10n.t(.remindMeHelp))
            Button(L10n.t(.markProjectsInactive, targets.count)) {
                appState.setActive(false, forGroups: targets)
            }
            .help(L10n.t(.markProjectActiveHelp))
            Button(L10n.t(.markProjectsActive, targets.count)) {
                appState.setActive(true, forGroups: targets)
            }
            Divider()
            Button(L10n.t(.makeFavorite)) { appState.setFavorite(true, forGroups: targets) }
            Button(L10n.t(.unmakeFavorite)) { appState.setFavorite(false, forGroups: targets) }
            colorPicker(current: group.color) { color in
                Telemetry.count(.colorSet); for id in targets { appState.updateGroup(id) { $0.color = color } }
            }
            Divider()
            bulkFolderPicker(targets)
            Divider()
            Button(L10n.t(.closeProjects, targets.count), role: .destructive) {
                confirmClose(targets)
            }
        } else {
            // Grouped by what the item acts on, in that order: the project's
            // attention, then what it *is*, then where it lives, then ending it.
            // Attention comes first because that is what the app is for; closing
            // stands alone at the bottom because it is the one step that destroys
            // something.
            GroupAttentionMenu(group: group)
            Divider()
            Button(group.favorite ? L10n.t(.unmakeFavorite) : L10n.t(.makeFavorite)) {
                appState.updateGroup(group.id) { $0.favorite.toggle() }
            }
            .help(L10n.t(.favoriteHelp))
            Button(L10n.t(.rename)) { rename(group: group) }
            colorPicker(current: group.color) { color in
                Telemetry.count(.colorSet); appState.updateGroup(group.id) { $0.color = color }
            }
            Divider()
            folderPicker(for: group)
            Button(L10n.t(.moveToNewWindow)) {
                openWindow(value: appState.moveGroupToNewWindow(group.id))
            }
            .help(L10n.t(.moveToNewWindowHelp))
            Divider()
            Button(L10n.t(.closeProject), role: .destructive) { confirmClose(group) }
        }
    }

    /// "Move to folder" for a batch.
    @ViewBuilder
    private func bulkFolderPicker(_ targets: [UUID]) -> some View {
        let window = appState.window(for: windowID)
        Menu(L10n.t(.moveToFolder)) {
            ForEach(window?.folders ?? []) { folder in
                Button(folder.name) {
                    appState.moveGroups(targets, toFolder: folder.id, inWindow: windowID)
                }
            }
            Divider()
            Button(L10n.t(.newFolder)) { promptNewFolder(containing: targets) }
            Button(L10n.t(.noFolder)) {
                appState.moveGroups(targets, toFolder: nil, inWindow: windowID)
            }
        }
    }

    /// New folder holding a whole batch — the folder is created first, then the
    /// projects move in, so a cancelled prompt leaves nothing behind.
    private func promptNewFolder(containing targets: [UUID]) {
        appState.promptText(title: L10n.t(.newFolderTitle), value: "") { name in
            guard !name.isEmpty else { return }
            Telemetry.count(.folderCreated)
            let folder = appState.addFolder(name: name, inWindow: windowID)
            appState.moveGroups(targets, toFolder: folder.id, inWindow: windowID)
        }
    }

    /// Confirm before closing several projects at once — it ends every terminal
    /// in all of them, so the count is spelled out.
    private func confirmClose(_ ids: [UUID]) {
        let alert = NSAlert()
        alert.messageText = L10n.t(.closeProjects, ids.count)
        alert.informativeText = L10n.t(
            .closeProjectsBody, ids.count, appState.terminalCount(inGroups: ids))
        alert.alertStyle = .warning
        alert.addButton(withTitle: L10n.t(.closeProjects, ids.count))
        alert.addButton(withTitle: L10n.t(.cancel))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        appState.closeGroups(ids)
        multiSelection = []
    }

    /// Confirm before closing a project — it ends the project's terminals.
    private func confirmClose(_ group: SessionGroup) {
        let count = appState.sessions(in: group).count
        let alert = NSAlert()
        alert.messageText = L10n.t(.closeProject)
        alert.informativeText = L10n.t(.closeProjectBody, group.name, count)
        alert.alertStyle = .warning
        alert.addButton(withTitle: L10n.t(.closeProject))
        alert.addButton(withTitle: L10n.t(.cancel))
        if alert.runModal() == .alertFirstButtonReturn {
            appState.closeGroup(group.id)
        }
    }

    /// `isActive` marks the terminal this project is currently showing — the one
    /// the tab bar has open. Outlined in its state colour, exactly like the tab,
    /// so the sidebar answers "which one am I in, and what is it doing" without
    /// opening the project.
    /// `lastRowID`: the last row standing under this terminal's project. A project dragged over
    /// the terminal lands after that project, so its line is drawn below that row.
    private func sessionRow(_ session: TerminalSession, isActive: Bool = false,
                            showBranch: Bool = false, lastRowID: UUID? = nil) -> some View {
        // What this terminal is on: the first prompt, the last one, or the name
        // Claude Code gave the conversation — whichever Settings → Project panel
        // asks for. Its own row, so the line above can stay the fixed answer to
        // "which checkout is this?" while this one changes with the work.
        // The terminal's name, the one its tab wears (`AppState.tabName`) — not its path,
        // which every terminal of one checkout shares, so the row that mattered came second.
        let name = appState.tabName(for: session)
        // The line under it, unless it would only repeat the name.
        let task = appState.rowPrompt(for: session).flatMap { Titles.saysTheSame($0, name) ? nil : $0 }
        // The path tells terminals apart only when they are in different folders.
        let showsPath = appState.shows(.path)
            && !(appState.group(of: session).map { appState.sharesDirectory($0) } ?? false)
        // Not a Button: a button keeps the mouse for its click, so a drag never started from a
        // terminal row. A tap opens the terminal; for accessibility the row stays a button.
        return Group {
            // Top-aligned: the state icon stands on the row's first line, where the project's
            // tree line ends — not in the middle of a row that may be three lines high.
            HStack(alignment: .top, spacing: 6) {
                // The state, and under it what Claude still runs in the
                // background: a terminal that looks idle may be busy with a dev
                // server or an agent, and the state alone does not say so.
                VStack(spacing: 3) {
                    SessionStateIcon(session: session)
                    if appState.shows(.backgroundTasks),
                       let tasks = appState.backgroundTasks[session.id] {
                        BackgroundTasksBadge(tasks: tasks)
                    }
                }
                .padding(.top, 1)
                if let color = session.color.color {
                    ColorTag(color: color, height: 10)
                        .padding(.top, 4)
                }
                VStack(alignment: .leading, spacing: 1) {
                    // The terminal's name, and where it is when that tells it apart.
                    HStack(spacing: 5) {
                        Text(name).lineLimit(1)
                        if session.isMain {
                            PixelIcon(sprite: PixelSprites.star, size: 10, tint: .yellow)
                                .help(L10n.t(.mainTerminalHelp))
                        }
                        if showsPath {
                            Text(session.shortPath)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer(minLength: 4)
                        // Which model, and how full its context is — at the
                        // right edge, so a column of rings reads down the list.
                        // Both off by default (Settings → Project panel).
                        if let usage = appState.contextUsage[session.id] {
                            if appState.shows(.model) { ModelLabel(model: usage.model) }
                            if appState.shows(.contextUsage) { ContextRing(usage: usage) }
                            // A running turn keeps the cache warm — no clock then.
                            if appState.shows(.cacheTimer), session.state != .running,
                               let expires = usage.cacheExpiresAt {
                                CacheTimer(expiresAt: expires)
                            }
                        }
                    }
                    if showBranch, let branch = appState.branches[session.id] {
                        branchLine(branch, pr: appState.pullRequests[session.id])
                    }
                    if appState.shows(.note), let note = session.note {
                        NoteLine(note: note)
                    }
                    // The prompt and how long ago something last happened here.
                    // The age sits at the right edge, the same place it sits in
                    // every other list, so a column of ages can be read down
                    // instead of hunted for at the end of each prompt. It stays on
                    // the row without a prompt as well, so a question or an error
                    // still says how long it has been one.
                    let shownTask = appState.shows(.task) ? task : nil
                    let showsAge = appState.shows(.age)
                    if shownTask != nil || (showsAge && session.state.needsAttention) {
                        HStack(spacing: 5) {
                            if let task = shownTask {
                                Text(task)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            if showsAge {
                                WaitingTimeText(since: session.stateSince)
                            }
                        }
                    }
                    if appState.shows(.tags) {
                        TagChips(tags: session.tags) { appState.removeTag($0, from: session.id) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if appState.shows(.snooze), let until = appState.snoozeEnd(for: session),
                   until > Date() {
                    SnoozeBadge(until: until)
                }
            }
            // The whole row is the target, not only its text: a click into the empty part of
            // the row fell through to the project and opened that instead.
            .padding(.vertical, 3)
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
        }
        .onTapGesture { appState.select(session: session, byHand: true) }
        // A tag of its own, which the selection never holds: without one the row takes the tag
        // of what contains it, and a selected project or folder painted all its terminals grey.
        // The tap above opens the terminal; the List does not select it.
        .tag(session.id)
        .selectionDisabled()
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { appState.select(session: session, byHand: true) }
        .overlay(
            RoundedRectangle(cornerRadius: 5)
                .strokeBorder(isActive ? session.state.tint : .clear, lineWidth: 1.5)
        )
        // A terminal is dragged on its own — into another project, or to another place in its
        // own. It travels as a pane does, so the tab bar takes it too.
        .draggable(DragInFlight.begin(.terminal(session.id))) {
            Label(appState.tabName(for: session), systemImage: "terminal")
                .padding(.horizontal, 8).padding(.vertical, 4)
        }
        .background(GeometryReader { geo in
            Color.clear.onAppear { rowHeights[session.id] = geo.size.height }
                .onChange(of: geo.size.height) { _, new in rowHeights[session.id] = new }
        })
        .overlay(insertionLine(session.id))
        .onDrop(
            of: [.json],
            delegate: SidebarDropDelegate(
                height: { rowHeights[session.id] ?? 30 },
                resolve: { item, lower in slot(item, onTerminal: session, lowerHalf: lower,
                                           lastRowID: lastRowID ?? session.id) },
                mark: mark(from: session.id),
                perform: { item, slot in drop(item, onTerminal: session, at: slot) }))
        .help(sessionTooltip(session))
        .contextMenu {
            SessionAttentionMenu(session: session)
            Divider()
            TagMenu(session: session)
            MainTerminalMenuItem(session: session)
            Divider()
            Button(L10n.t(.rename)) { appState.promptRename(session: session) }
            colorPicker(current: session.color) { color in
                Telemetry.count(.colorSet); appState.update(session.id) { $0.color = color }
            }
            Button(L10n.t(.startupCommand)) { appState.promptStartupCommand(session: session) }
                .help(L10n.t(.startupCommandHelp))
            Divider()
            Button(L10n.t(.close), role: .destructive) { appState.closeSession(session.id) }
        }
    }

    /// The branch and its PR, each only while its detail is switched on. The PR
    /// pill can stand alone: hiding the branch name is about width, not about
    /// losing the review state.
    @ViewBuilder
    private func branchLine(_ branch: String, pr: PullRequest?) -> some View {
        // A trunk branch says nothing about a checkout: shown only when asked for (`trunkBranch`).
        let showsBranch = appState.sidebarDetails.showsBranch(branch)
        let shownPR = appState.shows(.pullRequest) ? pr : nil
        if showsBranch || shownPR != nil {
            HStack(spacing: 4) {
                if showsBranch { BranchText(branch: branch, trim: appState.sidebarDetails.branchTrim) }
                if let shownPR { PullRequestPill(pr: shownPR) }
            }
        }
    }

    private func sessionTooltip(_ session: TerminalSession) -> String {
        var lines = [session.currentDirectory]
        if let note = session.note { lines.append("📝 \(note)") }
        if let summary = session.aiSummary { lines.append("🔮 \(summary)") }
        if !session.tags.isEmpty { lines.append("Tags: \(session.tags.joined(separator: ", "))") }
        return lines.joined(separator: "\n")
    }

    private func attentionSummary(_ group: SessionGroup) -> some View {
        attentionSummary(appState.sessions(in: group))
    }

    /// Badge row for any set of terminals (a project, or a folder's projects taken
    /// together). Silent terminals are left out — a snoozed or parked project must
    /// not keep a badge lit while it is meant to be quiet.
    private func attentionSummary(_ all: [TerminalSession]) -> some View {
        StateSummaryBadges(sessions: all.filter { !appState.isMuted($0) })
    }

    @ViewBuilder
    private func colorPicker(current: SessionColor, apply: @escaping (SessionColor) -> Void) -> some View {
        Menu(L10n.t(.color)) {
            ForEach(SessionColor.allCases) { option in
                Button {
                    apply(option)
                } label: {
                    HStack {
                        Text(option == .none ? L10n.t(.colorNone) : option.rawValue.capitalized)
                        if option == current { Image(systemName: "checkmark") }
                    }
                }
            }
        }
        .help(L10n.t(.colorHelp))
    }

    private func rename(group: SessionGroup) {
        appState.promptText(title: L10n.t(.renameGroup), value: group.name) { name in
            appState.updateGroup(group.id) { $0.name = name }
        }
    }
}

/// Bottom bar of the project panel: project-settings icons + quick switcher.
struct SidebarBottomBar: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.openSettings) private var openSettings
    @AppStorage("settingsTab") private var settingsTab: SettingsTab = .general
    let windowID: UUID

    var body: some View {
        HStack(spacing: 2) {
            // Search / quick switcher (far left). The tooltip names the keys that open it.
            barButton("magnifyingglass", help: L10n.t(.searchTooltip, appState.searchShortcutLabels)) {
                appState.showQuickSwitcher()
            }
            Spacer()
            // Settings (far right) — on the page about this panel, not on whichever
            // tab was open last. ⌘, still opens the last one.
            barButton("gearshape", help: L10n.t(.projectPanelSettingsHelp)) {
                settingsTab = .projectPanel
                openSettings()
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(.bar)
        .overlay(Divider(), alignment: .top)
    }

    private func barButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: 26, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// A checked-out branch, wherever one is named: the project row while its
/// terminals agree on it, a terminal row when they do not. One view so both read
/// the same and the full name is always on hover.
///
/// It ends in an ellipsis rather than losing its middle: a branch is read from
/// the front — the prefix and the ticket (`feature/mvt/VOLL-1234-…`) are what
/// name the work, while the slug at the end only repeats what the ticket already
/// said. Dropping the middle cut the ticket in half and left two checkouts
/// reading the same from the left.
struct BranchText: View {
    let branch: String
    /// Which end gives way when the row is too narrow (Settings → Project
    /// panel). Defaulted, so a preview or an example needs no store.
    var trim: BranchTrim = .back

    var body: some View {
        Text(branch)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(trim.truncationMode)
            .help(branch)
    }
}

extension BranchTrim {
    /// "Where is it shortened" in the terms SwiftUI uses, which name the part
    /// that survives rather than the part that goes.
    var truncationMode: Text.TruncationMode {
        switch self {
        case .front: .head
        case .middle: .middle
        case .back: .tail
        }
    }
}

/// When a "how long ago" label has to redraw: at the moments its text changes, counted
/// from `since` — every second while it counts seconds, on the minute while it counts
/// minutes, then on the hour and on the day (`WaitingTimeText.format` shows two units
/// at most). A cadence counted from the moment the view appeared left a label up to a
/// minute behind, and redrew a "2d 3h" every minute for nothing.
struct AgeSchedule: TimelineSchedule {
    let since: Date

    func entries(from start: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
        var next = start
        return AnyIterator {
            defer { next = Self.nextChange(after: next, since: since) }
            return next
        }
    }

    /// The first moment after `date` at which the age counted from `since` reads
    /// differently. Pure.
    static func nextChange(after date: Date, since: Date) -> Date {
        let age = date.timeIntervalSince(since)
        // A clock that moved back reads "0s" until the age reaches one second.
        guard age >= 0 else { return since.addingTimeInterval(1) }
        let unit: TimeInterval = age < 60 ? 1 : age < 86_400 ? 60 : age < 7 * 86_400 ? 3_600 : 86_400
        return since.addingTimeInterval(((age / unit).rounded(.down) + 1) * unit)
    }
}

/// "12m" — how long ago the state last changed, redrawn when the text changes (`AgeSchedule`).
struct WaitingTimeText: View {
    let since: Date

    var body: some View {
        TimelineView(AgeSchedule(since: since)) { context in
            Text(Self.format(context.date.timeIntervalSince(since)))
                .font(.caption2)
                .foregroundStyle(.secondary)
                // "3m" is the last thing that should wrap when a panel gets
                // narrow — it would break into two lines and push the row open.
                .lineLimit(1)
                .fixedSize()
        }
    }
}

/// "Mark as main terminal" and back: the star on the row, and a place under its project that
/// folding the project does not take away. In the project panel and on the tab.
struct MainTerminalMenuItem: View {
    @EnvironmentObject var appState: AppState
    let session: TerminalSession

    var body: some View {
        Button(session.isMain ? L10n.t(.unmarkMainTerminal) : L10n.t(.markMainTerminal)) {
            appState.update(session.id) { $0.isMain.toggle() }
        }
        .help(L10n.t(.mainTerminalHelp))
    }
}

/// Row heights by id, kept out of SwiftUI's view state on purpose (`rowHeights`).
final class RowHeights {
    private var heights: [UUID: CGFloat] = [:]

    subscript(id: UUID) -> CGFloat? {
        get { heights[id] }
        set { heights[id] = newValue }
    }
}
