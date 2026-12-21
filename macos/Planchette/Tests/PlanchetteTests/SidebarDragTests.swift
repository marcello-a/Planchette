import AppKit
import SwiftUI
import XCTest
@testable import Planchette

final class SidebarDragItemTests: XCTestCase {
    func testEveryKindSurvivesTheTrip() {
        let a = UUID(), b = UUID()
        for item in [SidebarDragItem.projects([a, b]), .terminal(a), .folder(b)] {
            XCTAssertEqual(SidebarDragItem(encoded: item.encoded), item)
        }
    }

    func testATerminalTravelsAsAPaneSoTheTabBarTakesIt() {
        let id = UUID()
        XCTAssertEqual(TabDragItem(encoded: SidebarDragItem.terminal(id).encoded), .pane(id))
        XCTAssertEqual(SidebarDragItem(encoded: TabDragItem.tab(id).encoded), .terminal(id),
                       "a tab dragged into the panel is its first terminal")
    }

    func testItIsJSONNeverText() {
        let data = SidebarDragItem.projects([UUID()]).encoded
        XCTAssertNotNil(try? JSONSerialization.jsonObject(with: data), "a terminal types text, not JSON")
        XCTAssertNil(TabDragItem(encoded: data), "the tab bar lets a project drag go")
        XCTAssertNil(SidebarDragItem(encoded: Data(UUID().uuidString.utf8)), "plain text is not a drag of ours")
        XCTAssertNil(SidebarDragItem(encoded: Data(#"{"planchetteProjects":"nonsense"}"#.utf8)))
    }
}

final class FolderOrderTests: XCTestCase {
    private func window(_ names: [String]) -> (WindowModel, [UUID]) {
        var window = WindowModel()
        var ids: [UUID] = []
        for name in names {
            var folder = ProjectFolder(name: name)
            let project = UUID()
            folder.groupIDs = [project]
            window.folders.append(folder)
            window.groupIDs.append(project)
            ids.append(folder.id)
        }
        return (window, ids)
    }

    func testAFolderMovesBeforeAnotherAndToTheEnd() {
        var (w, ids) = window(["a", "b", "c"])
        w.moveFolder(ids[2], before: ids[0])
        XCTAssertEqual(w.folders.map(\.name), ["c", "a", "b"])
        w.moveFolder(ids[2], before: nil)
        XCTAssertEqual(w.folders.map(\.name), ["a", "b", "c"])
    }

    func testTheProjectsFollowTheirFolders() {
        var (w, ids) = window(["a", "b"])
        let projectsOfB = w.folders[1].groupIDs
        w.moveFolder(ids[1], before: ids[0])
        XCTAssertEqual(Array(w.groupIDs.prefix(1)), projectsOfB, "filed projects stand in folder order")
    }

    func testOntoItselfChangesNothing() {
        var (w, ids) = window(["a", "b"])
        let before = w
        w.moveFolder(ids[0], before: ids[0])
        w.moveFolder(ids[0], before: ids[1])
        XCTAssertEqual(w.folders.map(\.id), before.folders.map(\.id))
    }
}

/// Where a terminal dragged in the project panel lands, against the line the hover drew.
final class SidebarDropRulesTests: XCTestCase {
    private let a = UUID(), b = UUID(), c = UUID(), d = UUID()
    /// [a] [b|c] [d]: a split tab between two plain ones.
    private var strip: [SplitLayout] { [.leaf(a), .row([.leaf(b), .leaf(c)]), .leaf(d)] }

    /// What a drop in the same project does: the dragged terminal out to a tab of its own,
    /// before the landing terminal's tab.
    private func dropped(_ id: UUID, at slot: SidebarDropSlot, in strip: [SplitLayout]) -> [SplitLayout] {
        let before = SidebarDropRules.landing(at: slot, dragged: id, strip: strip)
        guard before != id else { return strip }
        let to = before.flatMap { TabStrip.index(of: $0, in: strip) } ?? strip.count
        return TabStrip.extractPane(id, before: to, in: strip) ?? strip
    }

    func testOverASplitTabTheLineMovesToTheTabsEdge() {
        XCTAssertEqual(SidebarDropRules.terminalSlot(over: c, lowerHalf: false, strip: strip),
                       SidebarDropSlot(rowID: b, place: .above), "no tab can stand between b and c")
        XCTAssertEqual(SidebarDropRules.terminalSlot(over: b, lowerHalf: true, strip: strip),
                       SidebarDropSlot(rowID: c, place: .below))
        XCTAssertEqual(SidebarDropRules.terminalSlot(over: a, lowerHalf: true, strip: strip),
                       SidebarDropSlot(rowID: a, place: .below))
    }

    func testItLandsWhereTheLineWas() {
        // Every terminal, onto every row, in either half: it ends up a tab of its own, right
        // above the tab the line is above, or right below the tab the line is below.
        for dragged in [a, b, c, d] {
            for row in [a, b, c, d] {
                for lower in [false, true] {
                    let slot = SidebarDropRules.terminalSlot(over: row, lowerHalf: lower, strip: strip)
                    let result = dropped(dragged, at: slot, in: strip)
                    guard let at = TabStrip.index(of: dragged, in: result) else {
                        return XCTFail("the terminal is gone")
                    }
                    if TabStrip.index(of: slot.rowID, in: strip) == TabStrip.index(of: dragged, in: strip),
                       strip[TabStrip.index(of: dragged, in: strip)!].leaves.count == 1 {
                        XCTAssertEqual(result, strip, "a tab dropped beside itself stays")
                        continue
                    }
                    XCTAssertEqual(result[at], .leaf(dragged), "a tab of its own")
                    // The line's tab, without the dragged terminal when it was one of its panes.
                    let lineTab = Set(strip[TabStrip.index(of: slot.rowID, in: strip)!].leaves).subtracting([dragged])
                    let neighbour = slot.place == .above ? at + 1 : at - 1
                    XCTAssertTrue(result.indices.contains(neighbour)
                                  && !lineTab.isDisjoint(with: result[neighbour].leaves),
                                  "right \(slot.place == .above ? "above" : "below") the line's tab")
                }
            }
        }
    }

    func testExplicitMoves() {
        let order = { (s: [SplitLayout]) in s.map(\.leaves) }
        // d above a: first.
        XCTAssertEqual(order(dropped(d, at: SidebarDropSlot(rowID: a, place: .above), in: strip)),
                       [[d], [a], [b, c]])
        // a below the split tab: after it.
        XCTAssertEqual(order(dropped(a, at: SidebarDropSlot(rowID: c, place: .below), in: strip)),
                       [[b, c], [a], [d]])
        // b above its own tab: out of it, in its place.
        XCTAssertEqual(order(dropped(b, at: SidebarDropSlot(rowID: b, place: .above), in: strip)),
                       [[a], [b], [c], [d]])
        // c below its own tab: out of it, after the rest.
        XCTAssertEqual(order(dropped(c, at: SidebarDropSlot(rowID: c, place: .below), in: strip)),
                       [[a], [b], [c], [d]])
        // b below a: out of the split tab right after a, not past the rest of its tab.
        XCTAssertEqual(order(dropped(b, at: SidebarDropSlot(rowID: a, place: .below), in: strip)),
                       [[a], [b], [c], [d]])
        // Below the last tab: the end.
        XCTAssertNil(SidebarDropRules.landing(at: SidebarDropSlot(rowID: d, place: .below), dragged: a, strip: strip))
    }

    func testFromAnotherProjectItLandsInTheGap() {
        // A terminal of another project is not in this strip: the landing is still the tab after
        // the line.
        let x = UUID()
        XCTAssertEqual(SidebarDropRules.landing(at: SidebarDropSlot(rowID: a, place: .below), dragged: x, strip: strip), b)
        XCTAssertEqual(SidebarDropRules.landing(at: SidebarDropSlot(rowID: c, place: .above), dragged: x, strip: strip), b)
        XCTAssertNil(SidebarDropRules.landing(at: SidebarDropSlot(rowID: a, place: .into), dragged: x, strip: strip),
                     "into a project is its end")
    }

    func testProjectsBesideAProjectWithRowsUnderItOnlyAbove() {
        let p = UUID()
        XCTAssertEqual(SidebarDropRules.projectSlot(over: p, lowerHalf: true, hasRowsUnder: false).place, .below)
        XCTAssertEqual(SidebarDropRules.projectSlot(over: p, lowerHalf: true, hasRowsUnder: true).place, .above,
                       "below an open project's row is above its first terminal")
        XCTAssertEqual(SidebarDropRules.projectSlot(over: p, lowerHalf: false, hasRowsUnder: false).place, .above)
    }
}

/// The hover reads the kind of a drag from `DragInFlight`, which `draggable` fills when it builds
/// its payload. That must happen when a drag starts, never while a row is drawn: a payload built
/// on every redraw would tell every hover it is the last row drawn.
@MainActor
final class DragInFlightTests: XCTestCase {
    private static var drawn = 0

    private struct Row: View {
        let id: UUID
        var body: some View {
            List {
                Text("terminal")
                    .draggable(DragInFlight.begin(.terminal(id)))
                    .onAppear { DragInFlightTests.drawn += 1 }
            }
        }
    }

    func testDrawingARowStartsNoDrag() {
        DragInFlight.item = nil
        Self.drawn = 0
        let host = NSHostingView(rootView: Row(id: UUID()))
        host.frame = NSRect(x: 0, y: 0, width: 300, height: 120)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        for _ in 0..<3 {
            host.layoutSubtreeIfNeeded()
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertGreaterThan(Self.drawn, 0, "the row was drawn")
        XCTAssertNil(DragInFlight.item, "drawing a row must not announce a drag")
    }
}
