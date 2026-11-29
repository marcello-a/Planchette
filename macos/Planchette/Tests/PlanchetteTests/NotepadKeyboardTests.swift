import AppKit
import XCTest
@testable import Planchette

/// Closing the pad gives the keyboard back to its terminal (⌘J, the tab bar's button, the pad's
/// own Close) — but only when the pad had it.
@MainActor
final class NotepadKeyboardTests: XCTestCase {
    /// Stands in for the terminal: a view that takes the keyboard.
    private final class Terminal: NSView {
        override var acceptsFirstResponder: Bool { true }
    }

    private var window: NSWindow!
    private var terminal: Terminal!
    private var pad: NotepadTextView!
    private var other: Terminal!

    override func setUp() async throws {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                          styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        terminal = Terminal(frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        other = Terminal(frame: NSRect(x: 300, y: 200, width: 300, height: 200))
        pad = NotepadTextView(frame: NSRect(x: 300, y: 0, width: 300, height: 200))
        for view in [terminal!, other!, pad!] as [NSView] { window.contentView?.addSubview(view) }
    }

    override func tearDown() async throws {
        window.close()
        window = nil
    }

    func testAPadWithTheKeyboardHandsItToTheTerminal() {
        XCTAssertTrue(window.makeFirstResponder(pad))
        NotepadKeyboard.close(handingTo: terminal) { pad.removeFromSuperview() }
        XCTAssertTrue(window.firstResponder === terminal)
    }

    func testTheTerminalGetsTheKeyboardEvenWhileThePadIsStillOnScreen() {
        // SwiftUI takes the pad away later than `close` returns.
        XCTAssertTrue(window.makeFirstResponder(pad))
        NotepadKeyboard.close(handingTo: terminal) {}
        XCTAssertTrue(window.firstResponder === terminal)
    }

    func testAKeyboardSomewhereElseStaysThere() {
        XCTAssertTrue(window.makeFirstResponder(other))
        NotepadKeyboard.close(handingTo: terminal) { pad.removeFromSuperview() }
        XCTAssertTrue(window.firstResponder === other)
    }

    func testTheCloseRunsWithoutATerminal() {
        XCTAssertTrue(window.makeFirstResponder(pad))
        var closed = false
        NotepadKeyboard.close(handingTo: nil) { closed = true }
        XCTAssertTrue(closed)
    }
}
