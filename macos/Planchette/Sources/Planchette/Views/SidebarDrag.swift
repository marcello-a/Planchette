import SwiftUI
import UniformTypeIdentifiers

/// What a drag in the project panel carries: projects (a multi-selection drags all of them), one
/// terminal, or one folder.
///
/// It travels as JSON, like a tab's drag (`TabDragItem`), never as text: a terminal accepts
/// dropped text and types it at the prompt, so a project dragged over a terminal as plain text
/// typed its ids into the shell. A terminal travels exactly as a dragged pane does, so the tab
/// bar and the panes read it too — and a tab or a pane dragged into the panel reads as one.
enum SidebarDragItem: Equatable {
    case projects([UUID])
    case terminal(UUID)
    case folder(UUID)

    static let typeIdentifier = TabDragItem.typeIdentifier

    var encoded: Data {
        switch self {
        case .terminal(let id):
            return TabDragItem.pane(id).encoded
        case .projects(let ids):
            // One string, like every other drag of ours: a reader that knows only tabs and panes
            // sees an unknown key and lets it go.
            return Self.json(["planchetteProjects": ids.map(\.uuidString).joined(separator: " ")])
        case .folder(let id):
            return Self.json(["planchetteFolder": id.uuidString])
        }
    }

    init?(encoded data: Data) {
        if let item = TabDragItem(encoded: data), let id = item.terminal {
            self = .terminal(id)
            return
        }
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              object.count == 1, let (key, value) = object.first, let text = value as? String
        else { return nil }
        switch key {
        case "planchetteProjects":
            let ids = text.split(separator: " ").compactMap { UUID(uuidString: String($0)) }
            guard !ids.isEmpty else { return nil }
            self = .projects(ids)
        case "planchetteFolder":
            guard let id = UUID(uuidString: text) else { return nil }
            self = .folder(id)
        default:
            return nil
        }
    }

    private static func json(_ object: [String: String]) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
    }
}

extension SidebarDragItem: Transferable {
    struct NotOurs: Error {}

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(contentType: .json) { item in
            item.encoded
        } importing: { data in
            guard let item = SidebarDragItem(encoded: data) else { throw NotOurs() }
            return item
        }
    }
}

/// What the drag under way carries, known from the moment it began. `DropInfo` hands a drag's data
/// over only at the drop, yet the hover has to say already what the drop will do: a terminal goes
/// *into* a project row, a project lands *beside* it, a folder is refused there. Every drag the
/// panel can receive records itself here when it starts — the panel's own rows through
/// `draggable`, whose payload is built when the drag begins, the tab bar and the pane titles in
/// their `onDrag`. A drag nobody announced (`nil`) shows no mark and is still taken: the drop
/// decides on the data it really carries.
@MainActor
enum DragInFlight {
    static var item: SidebarDragItem?

    /// Record `item` as the drag that is starting, and hand it on as the payload.
    static func begin(_ item: SidebarDragItem) -> SidebarDragItem {
        self.item = item
        return item
    }
}

/// Where a drop in the project panel lands, and so where its mark is drawn: a line above or below
/// a row, or the row itself outlined when the drop goes into it. The hover and the drop ask the
/// same rules, so the terminal or project lands where the mark was.
struct SidebarDropSlot: Equatable {
    enum Place: Equatable {
        case above, below, into
    }

    let rowID: UUID
    let place: Place
}

/// The rules behind a drop on a row, apart from the view so they can be tested.
enum SidebarDropRules {
    /// A terminal over a terminal row. It lands as a tab of its own, so it can only stand between
    /// tabs: over a pane of a split tab, the slot moves to that tab's edge — above its first pane,
    /// below its last — and the line is drawn where the terminal will be, not between two panes
    /// it cannot come between.
    static func terminalSlot(over row: UUID, lowerHalf: Bool, strip: [SplitLayout]) -> SidebarDropSlot {
        guard let at = TabStrip.index(of: row, in: strip) else {
            return SidebarDropSlot(rowID: row, place: lowerHalf ? .below : .above)
        }
        let leaves = strip[at].leaves
        return lowerHalf
            ? SidebarDropSlot(rowID: leaves.last ?? row, place: .below)
            : SidebarDropSlot(rowID: leaves.first ?? row, place: .above)
    }

    /// The terminal a dropped terminal lands before (one of a tab), `nil` for the end of the
    /// strip. Above a tab is before it. Below a tab is before the next one. Either way, a tab the
    /// dragged terminal shares with other panes is named by one of those, since it stays where it
    /// is when the terminal leaves it; a tab of the dragged terminal alone is passed over, it goes
    /// with the terminal.
    static func landing(at slot: SidebarDropSlot, dragged: UUID, strip: [SplitLayout]) -> UUID? {
        guard slot.place != .into, let at = TabStrip.index(of: slot.rowID, in: strip) else { return nil }
        if slot.place == .above {
            return strip[at].leaves.first { $0 != dragged } ?? dragged
        }
        return strip.dropFirst(at + 1).first { $0.leaves != [dragged] }?.leaves.first { $0 != dragged }
    }

    /// Projects over a project row land above or below it. A project with rows standing under it
    /// — its open terminals, or the ones peeking out of a folded one — takes them only above:
    /// the gap below its row is above its own first terminal, not after the project. The place
    /// after it is over its terminals, marked below the last of them.
    static func projectSlot(over row: UUID, lowerHalf: Bool, hasRowsUnder: Bool) -> SidebarDropSlot {
        SidebarDropSlot(rowID: row, place: lowerHalf && !hasRowsUnder ? .below : .above)
    }
}

/// Drop handling for one row of the project panel. `dropDestination` only reports whether a drag
/// is over a view, never where — and "where" is the point of dropping into a list: above this row
/// or below it. `DropDelegate` reports the live location, so the mark follows the pointer and the
/// drop lands in the gap you aimed at. What the row does with which kind of drag is the row's
/// business (`resolve`, `perform`).
struct SidebarDropDelegate: DropDelegate {
    /// Row height, read from the row itself — the midpoint decides the gap.
    let height: () -> CGFloat
    /// Where `item` lands with the pointer in this row's lower or upper half; `nil` refuses it.
    /// Asked while hovering (with the drag `DragInFlight` knows) and again at the drop (with the
    /// data the drop really carries).
    let resolve: (_ item: SidebarDragItem, _ lowerHalf: Bool) -> SidebarDropSlot?
    /// Show a mark, or take this row's mark away (`nil`).
    let mark: (SidebarDropSlot?) -> Void
    let perform: (_ item: SidebarDragItem, _ slot: SidebarDropSlot) -> Void

    private func lowerHalf(_ info: DropInfo) -> Bool {
        info.location.y > height() / 2
    }

    private func hover(_ info: DropInfo) -> DropProposal {
        guard let item = DragInFlight.item else {
            mark(nil)
            return DropProposal(operation: .move)
        }
        let slot = resolve(item, lowerHalf(info))
        mark(slot)
        // A drop this row refuses says so under the pointer, instead of snapping back silently.
        return DropProposal(operation: slot == nil ? .forbidden : .move)
    }

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.json])
    }

    func dropEntered(info: DropInfo) {
        _ = hover(info)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        hover(info)
    }

    func dropExited(info: DropInfo) {
        mark(nil)
    }

    func performDrop(info: DropInfo) -> Bool {
        let lower = lowerHalf(info)
        mark(nil)
        DragInFlight.item = nil
        guard let provider = info.itemProviders(for: [.json]).first else { return false }
        provider.loadDataRepresentation(forTypeIdentifier: SidebarDragItem.typeIdentifier) { data, _ in
            guard let data, let item = SidebarDragItem(encoded: data) else { return }
            DispatchQueue.main.async {
                guard let slot = resolve(item, lower) else { return }
                perform(item, slot)
            }
        }
        return true
    }
}
