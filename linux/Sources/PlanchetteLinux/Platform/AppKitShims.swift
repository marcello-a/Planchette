import Foundation

// The AppKit names the shared sources use, backed by the GTK app. They carry
// only what the shared code asks of them; the GTK layer (App/) fills in the
// behavior through the hooks below.

// MARK: - NSApplication

enum NSApplication {
    static let didBecomeActiveNotification = Notification.Name("planchette.app.didBecomeActive")
    static let didResignActiveNotification = Notification.Name("planchette.app.didResignActive")

    enum ModalResponse: Equatable {
        case alertFirstButtonReturn, alertSecondButtonReturn, alertThirdButtonReturn, cancel
    }
}

/// The running application, as AppKit's `NSApp` names it.
@MainActor
final class LinuxApplication {
    /// True while one of the app's windows has the focus. Set by the GTK windows.
    var isActive = false {
        didSet {
            guard isActive != oldValue else { return }
            NotificationCenter.default.post(
                name: isActive ? NSApplication.didBecomeActiveNotification : NSApplication.didResignActiveNotification,
                object: nil)
        }
    }

    var appearance: Any?
    var keyWindow: NSWindow? { NSWindow.all.first { $0.isKeyWindow } }

    /// Set by the GTK layer: brings the main window to the front.
    var onActivate: (() -> Void)?

    func activate(ignoringOtherApps: Bool) { onActivate?() }

    /// The dock badge. Linux desktops have no common one; the window title carries it.
    let dockTile = DockTile()

    final class DockTile {
        var onChange: ((String?) -> Void)?
        var badgeLabel: String? { didSet { onChange?(badgeLabel) } }
    }
}

@MainActor let NSApp: LinuxApplication! = LinuxApplication()

// MARK: - NSWindow

/// A top-level window. The GTK layer subclasses nothing: it hands each window
/// closures for the few things the shared code asks.
@MainActor
final class NSWindow {
    static var all: [NSWindow] { registry.compactMap(\.window) }
    private struct Weak { weak var window: NSWindow? }
    private static var registry: [Weak] = []

    var isKeyWindow = false
    var onRaise: (() -> Void)?
    var onClose: (() -> Void)?
    var onFocusView: ((AnyObject) -> Void)?

    init() {
        Self.registry.removeAll { $0.window == nil }
        Self.registry.append(Weak(window: self))
    }

    func makeKeyAndOrderFront(_ sender: Any?) { onRaise?() }
    func close() { onClose?() }
    func performClose(_ sender: Any?) { onClose?() }

    @discardableResult
    func makeFirstResponder(_ view: AnyObject?) -> Bool {
        guard let view else { return false }
        onFocusView?(view)
        return true
    }
}

// MARK: - NSAlert

/// A modal question. `runModal` blocks in a nested GTK loop, as AppKit's does.
@MainActor
final class NSAlert {
    enum Style { case informational, warning, critical }

    var messageText = ""
    var informativeText = ""
    var alertStyle: Style = .informational
    private(set) var buttons: [String] = []

    func addButton(withTitle title: String) { buttons.append(title) }

    /// Set by the GTK layer: shows the alert and answers the index of the button.
    static var presenter: ((NSAlert) -> Int)?

    func runModal() -> NSApplication.ModalResponse {
        Self.response(forButton: Self.presenter?(self) ?? -1)
    }

    static func response(forButton index: Int) -> NSApplication.ModalResponse {
        switch index {
        case 0: return .alertFirstButtonReturn
        case 1: return .alertSecondButtonReturn
        case 2: return .alertThirdButtonReturn
        default: return .cancel
        }
    }
}

/// See the macOS `ModalAlert`: an alert from async code. It must not spin a nested
/// loop — main-queue code runs inside the Foundation pump's GLib source, which GLib
/// does not dispatch again while it is on the stack — so the alert is shown without
/// blocking and the caller awaits the button.
enum ModalAlert {
    /// Set by the GTK layer: shows the alert without blocking, answers the button's index.
    @MainActor static var asyncPresenter: ((NSAlert, @escaping (Int) -> Void) -> Void)?

    @MainActor
    static func run(_ alert: NSAlert) async -> NSApplication.ModalResponse {
        guard let present = asyncPresenter else { return .cancel }
        let index: Int = await withCheckedContinuation { continuation in
            present(alert) { continuation.resume(returning: $0) }
        }
        return NSAlert.response(forButton: index)
    }

    @MainActor
    static func show(_ alert: NSAlert) {
        Task { _ = await run(alert) }
    }
}

// MARK: - NSWorkspace

final class NSRunningApplication {
    let bundleIdentifier: String?
    init(bundleIdentifier: String?) { self.bundleIdentifier = bundleIdentifier }
}

final class NSWorkspace {
    static let shared = NSWorkspace()
    /// Desktop-wide events have no common source on Linux; nothing posts here.
    let notificationCenter = NotificationCenter()

    static let didActivateApplicationNotification = Notification.Name("planchette.workspace.didActivateApplication")
    static let screensDidWakeNotification = Notification.Name("planchette.workspace.screensDidWake")
    static let screensDidSleepNotification = Notification.Name("planchette.workspace.screensDidSleep")
    static let willSleepNotification = Notification.Name("planchette.workspace.willSleep")
    static let sessionDidResignActiveNotification = Notification.Name("planchette.workspace.sessionDidResignActive")
    static let sessionDidBecomeActiveNotification = Notification.Name("planchette.workspace.sessionDidBecomeActive")
    static let applicationUserInfoKey = "NSWorkspaceApplicationKey"

    /// Opens a URL or a file with the desktop's default handler.
    @discardableResult
    func open(_ url: URL) -> Bool {
        Desktop.open(url)
    }
}

/// `DistributedNotificationCenter`: no cross-process notifications on Linux.
enum DistributedNotificationCenter {
    static let center = NotificationCenter()
    static func `default`() -> NotificationCenter { center }
}

/// Opening things on the desktop: `xdg-open` (or `gio open`).
enum Desktop {
    @discardableResult
    static func open(_ url: URL) -> Bool {
        let target = url.isFileURL ? url.path : url.absoluteString
        for tool in ["/usr/bin/xdg-open", "/usr/bin/gio"] where FileManager.default.isExecutableFile(atPath: tool) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = tool.hasSuffix("gio") ? ["open", target] : [target]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            if (try? process.run()) != nil { return true }
        }
        Log.error("desktop.open_failed", "no xdg-open or gio to open \(target)")
        return false
    }
}

// MARK: - Displays

/// Whether every display sleeps. Linux has no portable answer without a
/// compositor protocol; the app's focus already slows the pollers.
enum Displays {
    static func allAsleep() -> Bool { false }
}
