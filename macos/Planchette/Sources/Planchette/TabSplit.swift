import Foundation

/// The tab strip of a project: an ordered list of tabs, each one a split tree of
/// terminals — the model of iTerm2. A tab with one leaf is the plain tab of old; a tab
/// with several is a window of split panes that lives under a single tab.
///
/// Everything here is pure and unit-tested. The rules it keeps, after every operation:
///
/// - every terminal of the project is a leaf of exactly one tab, once;
/// - there is no empty tab, no node with a single child, no row inside a row and no
///   column inside a column (`SplitLayout.normalized`);
/// - an operation that would change nothing answers `nil`, so a drop that puts a pane
///   back where it was is refused instead of animating.
enum TabStrip {
    // MARK: Reading

    /// The strip for exactly `ids`: leaves that are gone drop out (and a tab that held only
    /// those), a terminal that is in two places stays in the first, and a terminal that is in
    /// no tab gets one of its own at the end. `nil` — a project that never split anything, or
    /// state written before tabs held splits — is one tab per terminal.
    static func synced(_ tabs: [SplitLayout]?, to ids: [UUID]) -> [SplitLayout] {
        let allowed = Set(ids)
        var seen = Set<UUID>()
        var result: [SplitLayout] = []
        for tab in tabs ?? [] {
            if let kept = tab.pruned({ allowed.contains($0) && seen.insert($0).inserted }) {
                result.append(kept.normalized())
            }
        }
        for id in ids where seen.insert(id).inserted {
            result.append(.leaf(id))
        }
        return result
    }

    /// The tab a terminal is in.
    static func index(of id: UUID, in tabs: [SplitLayout]) -> Int? {
        tabs.firstIndex { $0.leaves.contains(id) }
    }

    /// Every terminal, tab by tab, pane by pane — the order the sidebar lists them in.
    static func order(_ tabs: [SplitLayout]) -> [UUID] {
        tabs.flatMap(\.leaves)
    }

    /// Which terminal is current once `id` is gone: its neighbour in the same tab; when it was
    /// alone in its tab, the tab to the right, else the one to the left.
    static func successor(of id: UUID, in tabs: [SplitLayout]) -> UUID? {
        guard let tab = index(of: id, in: tabs) else { return nil }
        let leaves = tabs[tab].leaves
        if leaves.count > 1, let at = leaves.firstIndex(of: id) {
            return at + 1 < leaves.count ? leaves[at + 1] : leaves[at - 1]
        }
        if tab + 1 < tabs.count { return tabs[tab + 1].leaves.first }
        if tab > 0 { return tabs[tab - 1].leaves.first }
        return nil
    }

    // MARK: The name of a tab

    /// The terminal that speaks for a tab — whose name, color and path the tab shows: the tab's
    /// stored title terminal when it is in the tab, else the first one. It is not the terminal
    /// that has the keyboard: moving a terminal into a tab, or clicking another pane, must not
    /// rename the tab.
    static func speaker(of tab: SplitLayout, anchors: [UUID]) -> UUID? {
        let leaves = tab.leaves
        return leaves.first { anchors.contains($0) } ?? leaves.first
    }

    /// The title terminals once the strip has changed from `old` to `new`: every tab keeps the
    /// one it had. Where two tabs became one, the one of the tab that was moved *into* — the one
    /// that held `target` — stays; a tab whose title terminal left or was closed takes its first
    /// terminal; a new tab is titled by its own terminal.
    static func carriedAnchors(
        old: [SplitLayout], oldAnchors: [UUID], new: [SplitLayout], preferring target: UUID?
    ) -> [UUID] {
        let oldSpeakers = old.compactMap { speaker(of: $0, anchors: oldAnchors) }
        let titled = Set(oldSpeakers)
        let targetsTitle = target
            .flatMap { id in old.first { $0.leaves.contains(id) } }
            .flatMap { speaker(of: $0, anchors: oldAnchors) }
        return new.compactMap { tab in
            let candidates = tab.leaves.filter { titled.contains($0) }
            if candidates.count > 1, let targetsTitle, candidates.contains(targetsTitle) { return targetsTitle }
            return candidates.first ?? tab.leaves.first
        }
    }

    // MARK: Changing

    /// The strip without a terminal; a tab it leaves empty goes with it.
    static func removing(_ id: UUID, from tabs: [SplitLayout]) -> [SplitLayout] {
        tabs.compactMap { $0.pruned { $0 != id }?.normalized() }
    }

    /// Move a tab to stand before the tab that is at index `before` now (`tabs.count` is the
    /// end). Moving it to where it stands is nothing.
    static func moveTab(from: Int, before: Int, in tabs: [SplitLayout]) -> [SplitLayout]? {
        guard tabs.indices.contains(from), (0...tabs.count).contains(before) else { return nil }
        var rest = tabs
        let tab = rest.remove(at: from)
        rest.insert(tab, at: before > from ? before - 1 : before)
        return rest == tabs ? nil : rest
    }

    /// Drop a whole tab on an edge of a pane of another tab: its panes join that tab, with
    /// the arrangement they had, and the strip loses one tab.
    static func dropTab(
        at from: Int, onto target: UUID, edge: LayoutEdge, in tabs: [SplitLayout]
    ) -> [SplitLayout]? {
        guard tabs.indices.contains(from),
              let to = index(of: target, in: tabs), to != from else { return nil }
        var rest = tabs
        let moving = rest.remove(at: from)
        let at = to > from ? to - 1 : to
        rest[at] = rest[at].inserting(moving, besides: target, edge: edge).normalized()
        return rest
    }

    /// Drop one pane on an edge of another pane — in its own tab (rearranging it) or in
    /// another one (joining it; a tab the pane leaves empty goes).
    static func dropPane(
        _ dragged: UUID, onto target: UUID, edge: LayoutEdge, in tabs: [SplitLayout]
    ) -> [SplitLayout]? {
        guard dragged != target,
              let from = index(of: dragged, in: tabs),
              let to = index(of: target, in: tabs) else { return nil }
        var rest = tabs
        var at = to
        if let remaining = rest[from].pruned({ $0 != dragged }) {
            rest[from] = remaining.normalized()
        } else {
            rest.remove(at: from)
            if to > from { at = to - 1 }
        }
        rest[at] = rest[at].inserting(.leaf(dragged), besides: target, edge: edge).normalized()
        return rest == tabs ? nil : rest
    }

    /// Take a pane out of its tab and make it a tab of its own, standing before the tab at
    /// index `before` (`tabs.count` is the end). A pane that is alone already just moves.
    static func extractPane(_ id: UUID, before: Int, in tabs: [SplitLayout]) -> [SplitLayout]? {
        guard let from = index(of: id, in: tabs), (0...tabs.count).contains(before) else { return nil }
        if tabs[from].leaves.count == 1 { return moveTab(from: from, before: before, in: tabs) }
        var rest = tabs
        guard let remaining = rest[from].pruned({ $0 != id }) else { return nil }
        rest[from] = remaining.normalized()
        rest.insert(.leaf(id), at: before)
        return rest
    }

    /// Every tab in one, as a grid: two tabs side by side, four as two over two. The
    /// arrangement inside each tab stays.
    static func combined(_ tabs: [SplitLayout]) -> [SplitLayout]? {
        guard tabs.count > 1 else { return nil }
        let columns = Int(Double(tabs.count).squareRoot().rounded(.up))
        let rows: [SplitLayout] = stride(from: 0, to: tabs.count, by: columns).map { start in
            let row = Array(tabs[start..<min(start + columns, tabs.count)])
            return row.count == 1 ? row[0] : .row(row)
        }
        return [(rows.count == 1 ? rows[0] : .column(rows)).normalized()]
    }

    /// Every pane a tab of its own, in the order they have. Nothing when that is so already.
    static func separated(_ tabs: [SplitLayout]) -> [SplitLayout]? {
        let leaves = order(tabs)
        return leaves.count == tabs.count ? nil : leaves.map { .leaf($0) }
    }
}

extension SplitLayout {
    /// Keep the leaves `keep` accepts, asking in order and so able to keep a terminal once;
    /// what is left collapses. `nil` when nothing is.
    func pruned(_ keep: (UUID) -> Bool) -> SplitLayout? {
        switch self {
        case .leaf(let id):
            return keep(id) ? self : nil
        case .row(let children):
            return Self.collapsed(children.compactMap { $0.pruned(keep) }, isRow: true)
        case .column(let children):
            return Self.collapsed(children.compactMap { $0.pruned(keep) }, isRow: false)
        }
    }

    private static func collapsed(_ children: [SplitLayout], isRow: Bool) -> SplitLayout? {
        if children.isEmpty { return nil }
        if children.count == 1 { return children[0] }
        return isRow ? .row(children) : .column(children)
    }

    /// Put `node` — a pane, or a whole arrangement — on an edge of the leaf `target`.
    func inserting(_ node: SplitLayout, besides target: UUID, edge: LayoutEdge) -> SplitLayout {
        switch self {
        case .leaf(let id):
            guard id == target else { return self }
            switch edge {
            case .left: return .row([node, self])
            case .right: return .row([self, node])
            case .top: return .column([node, self])
            case .bottom: return .column([self, node])
            }
        case .row(let children):
            return .row(children.map { $0.inserting(node, besides: target, edge: edge) })
        case .column(let children):
            return .column(children.map { $0.inserting(node, besides: target, edge: edge) })
        }
    }
}

/// What a drag of the tab bar or of a pane's title carries: a whole tab (named by its first
/// terminal) or one pane.
///
/// It travels as JSON, never as text. A terminal accepts dropped text and types it at the
/// prompt, so a tab dragged over a terminal as plain text would have typed its id into the
/// shell; JSON is a type the terminal does not take. (A type of our own would be cleaner, but an
/// undeclared one never reaches a drop target, and an unbundled dev build has no Info.plist to
/// declare it in.)
enum TabDragItem: Equatable {
    case tab(UUID)
    case pane(UUID)

    /// The pasteboard type of both.
    static let typeIdentifier = "public.json"

    var encoded: Data {
        let object: [String: String]
        switch self {
        case .tab(let id): object = ["planchetteTab": id.uuidString]
        case .pane(let id): object = ["planchettePane": id.uuidString]
        }
        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
    }

    init?(encoded data: Data) {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              object.count == 1, let (key, value) = object.first, let text = value as? String,
              let id = UUID(uuidString: text) else { return nil }
        switch key {
        case "planchetteTab": self = .tab(id)
        case "planchettePane": self = .pane(id)
        default: return nil
        }
    }
}

extension TabDragItem {
    /// A terminal the drag stands for: the pane itself, or the first pane of a tab.
    var terminal: UUID? {
        switch self {
        case .tab(let id), .pane(let id): return id
        }
    }
}

// MARK: Keyboard navigation

/// Where ⌘1–⌘9, ⌃Tab and ⌃⇧Tab land, as plain index arithmetic over a list (the tabs of a
/// project, or the projects of a window in sidebar order).
enum KeyboardNavigation {
    /// ⌘1–⌘8 pick that tab, ⌘9 the last one — the browser rule. `nil` past the end.
    static func tabIndex(forDigit digit: Int, count: Int) -> Int? {
        guard count > 0, (1...9).contains(digit) else { return nil }
        if digit == 9 { return count - 1 }
        return digit <= count ? digit - 1 : nil
    }

    /// One step forward (`by: 1`) or back (`by: -1`) from `current`, wrapping around. With nothing
    /// current, forward starts at the first and back at the last.
    static func step(from current: Int?, by delta: Int, count: Int) -> Int? {
        guard count > 0 else { return nil }
        guard let current else { return delta > 0 ? 0 : count - 1 }
        return ((current + delta) % count + count) % count
    }

    /// The one after `current` in `order` that `matches`, wrapping around. `current` itself comes
    /// last, and only when it matches; when it is not in the order, the search starts at the first.
    static func next<ID: Equatable>(after current: ID?, in order: [ID], where matches: (ID) -> Bool) -> ID? {
        let start = current.flatMap { order.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
        return (order[start...] + order[..<start]).first(where: matches)
    }
}

/// The terminals you were in, in order, like the pages of a browser: back, and forward again until
/// you go somewhere new. In memory only: after a restart there is no way back to tell of.
struct TerminalTrail: Equatable {
    private(set) var current: UUID?
    private var past: [UUID] = []
    private var future: [UUID] = []
    static let limit = 64

    /// You are in this terminal now. Where you already are changes nothing, so a step back or
    /// forward does not cut the trail when its terminal comes to the front.
    mutating func visit(_ id: UUID) {
        guard id != current else { return }
        if let current { past.append(current) }
        past = past.suffix(Self.limit)
        future = []
        current = id
    }

    /// The terminal you were in before this one; one that was closed since is skipped.
    mutating func back(exists: (UUID) -> Bool) -> UUID? {
        Self.step(&current, from: &past, to: &future, exists: exists)
    }

    /// The terminal you came back from, or nil when you are at the end of the trail.
    mutating func forward(exists: (UUID) -> Bool) -> UUID? {
        Self.step(&current, from: &future, to: &past, exists: exists)
    }

    private static func step(
        _ current: inout UUID?, from: inout [UUID], to: inout [UUID], exists: (UUID) -> Bool
    ) -> UUID? {
        while let id = from.popLast() {
            // A closed terminal between two visits of the same one leaves no step to take.
            guard exists(id), id != current else { continue }
            if let current { to.append(current) }
            current = id
            return id
        }
        return nil
    }
}
