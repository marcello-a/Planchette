import CGtk
import Foundation

// libdispatch's hooks for a foreign run loop — the ones CoreFoundation's own run loop
// uses: the event fd that becomes readable when work is queued on the main queue, and
// the call that drains it. Exported by libdispatch on Linux (shared and static).
@_silgen_name("_dispatch_get_main_queue_handle_4CF")
private func dispatchMainQueueHandle() -> Int32

@_silgen_name("_dispatch_main_queue_callback_4CF")
private func dispatchMainQueueDrain(_ message: UnsafeMutableRawPointer?)

/// Runs Foundation's main thread work under GTK's main loop, and only when there is any.
///
/// GTK owns the main loop; Foundation's main run loop — the main dispatch queue (and
/// with it the main actor and `OperationQueue.main`) and `Timer`s — would never run.
/// The app is woken for exactly two reasons:
/// - work was queued on the main queue: libdispatch's event fd becomes readable;
/// - a Foundation timer is due: one GLib timeout, set to the next fire date after each
///   pass (`RunLoop.limitDate(forMode:)` fires what is due and names the next date).
///
/// A timer scheduled from GTK code (a click) is not seen until the next pass, so a pass
/// also runs after every redraw, and at the latest after `longestSleep`.
///
/// Not reentrant on purpose: a GLib source is not dispatched again while its callback is
/// on the stack, so main-queue code must never spin a nested loop (see `ModalAlert`).
@MainActor
enum FoundationPump {
    /// The longest the app sleeps without a pass: what a timer that GTK code scheduled
    /// can be late by, at most.
    static let longestSleep: TimeInterval = 1.0

    private static var timerSource: guint = 0
    private static var scheduledFor: Date?

    /// libdispatch's event fd (non-blocking). Draining does not reset it: CoreFoundation
    /// reads it before it drains, so this does too, or it would stay readable.
    private static var mainQueueFD: Int32 = -1

    static func start() {
        let fd = dispatchMainQueueHandle()
        mainQueueFD = fd
        let callback: GUnixFDSourceFunc = { _, _, _ in
            MainActor.assumeIsolated { FoundationPump.drainMainQueue() }
            return 1
        }
        g_unix_fd_add_full(G_PRIORITY_DEFAULT, fd, G_IO_IN, callback, nil, nil)
        pass()
    }

    /// Work arrived on the main queue.
    private static func drainMainQueue() {
        var count: UInt64 = 0
        _ = read(mainQueueFD, &count, MemoryLayout<UInt64>.size)
        dispatchMainQueueDrain(nil)
        pass()
    }

    /// Fire the due timers, then sleep until the next one.
    static func pass() {
        let next = RunLoop.main.limitDate(forMode: .default) ?? .distantFuture
        let wake = min(next, Date().addingTimeInterval(longestSleep))
        // Already set for this moment or earlier: keep it.
        if timerSource != 0, let scheduledFor, scheduledFor <= wake { return }
        if timerSource != 0 { g_source_remove(timerSource) }
        let delay = UInt32(max(0, min(wake.timeIntervalSinceNow, longestSleep)) * 1000)
        scheduledFor = wake
        timerSource = g_timeout_add_full(G_PRIORITY_DEFAULT, delay, { _ in
            MainActor.assumeIsolated {
                FoundationPump.timerSource = 0
                FoundationPump.scheduledFor = nil
                FoundationPump.pass()
            }
            return 0
        }, nil, nil)
    }
}
