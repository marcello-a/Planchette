import CGtk
import Foundation

// Small, typed helpers over the GTK/GLib C API. GTK's cast macros are not
// visible to Swift, so pointers are converted through raw pointers here, in
// one place.

typealias Widget = UnsafeMutablePointer<GtkWidget>

@inline(__always) func cast<T>(_ pointer: UnsafeMutableRawPointer?) -> UnsafeMutablePointer<T> {
    pointer!.assumingMemoryBound(to: T.self)
}

@inline(__always) func raw<T>(_ pointer: UnsafeMutablePointer<T>?) -> UnsafeMutableRawPointer? {
    pointer.map { UnsafeMutableRawPointer($0) }
}

@inline(__always) func raw(_ pointer: OpaquePointer?) -> UnsafeMutableRawPointer? {
    pointer.map { UnsafeMutableRawPointer($0) }
}

@inline(__always) func widget<T>(_ pointer: UnsafeMutablePointer<T>?) -> Widget {
    cast(raw(pointer))
}

@inline(__always) func widget(_ pointer: OpaquePointer?) -> Widget {
    cast(UnsafeMutableRawPointer(pointer))
}

@inline(__always) func opaque<T>(_ pointer: UnsafeMutablePointer<T>?) -> OpaquePointer? {
    pointer.map { OpaquePointer($0) }
}

// MARK: - Signals

private final class Box<T> {
    let value: T
    init(_ value: T) { self.value = value }
}

private let releaseBox: GClosureNotify = { data, _ in
    guard let data else { return }
    Unmanaged<AnyObject>.fromOpaque(data).release()
}

@discardableResult
private func connect<F>(_ instance: UnsafeMutableRawPointer?, _ signal: String, _ handler: F, _ trampoline: GCallback) -> gulong {
    let data = Unmanaged.passRetained(Box(handler) as AnyObject).toOpaque()
    return g_signal_connect_data(instance, signal, trampoline, data, releaseBox, GConnectFlags(rawValue: 0))
}

private func unbox<F>(_ data: UnsafeMutableRawPointer?) -> F {
    (Unmanaged<AnyObject>.fromOpaque(data!).takeUnretainedValue() as! Box<F>).value
}

/// `void (*)(GObject *, gpointer)` — "clicked", "activate", "destroy", "changed", …
@discardableResult
func on(_ instance: UnsafeMutableRawPointer?, _ signal: String, _ handler: @escaping () -> Void) -> gulong {
    let trampoline: @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> Void = { _, data in
        (unbox(data) as () -> Void)()
    }
    return connect(instance, signal, handler, unsafeBitCast(trampoline, to: GCallback.self))
}

/// `gboolean (*)(GObject *, gpointer)` — "close-request".
@discardableResult
func onBool(_ instance: UnsafeMutableRawPointer?, _ signal: String, _ handler: @escaping () -> Bool) -> gulong {
    let trampoline: @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> gboolean = { _, data in
        (unbox(data) as () -> Bool)() ? 1 : 0
    }
    return connect(instance, signal, handler, unsafeBitCast(trampoline, to: GCallback.self))
}

/// `void (*)(GObject *, int, gpointer)` — VTE's "child-exited".
@discardableResult
func onInt(_ instance: UnsafeMutableRawPointer?, _ signal: String, _ handler: @escaping (Int32) -> Void) -> gulong {
    let trampoline: @convention(c) (UnsafeMutableRawPointer?, Int32, UnsafeMutableRawPointer?) -> Void = { _, value, data in
        (unbox(data) as (Int32) -> Void)(value)
    }
    return connect(instance, signal, handler, unsafeBitCast(trampoline, to: GCallback.self))
}

/// `void (*)(GObject *, gpointer arg, gpointer)` — "row-activated" (GtkListBoxRow*), "notify" (GParamSpec*).
@discardableResult
func onPointer(_ instance: UnsafeMutableRawPointer?, _ signal: String, _ handler: @escaping (UnsafeMutableRawPointer?) -> Void) -> gulong {
    let trampoline: @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> Void = { _, arg, data in
        (unbox(data) as (UnsafeMutableRawPointer?) -> Void)(arg)
    }
    return connect(instance, signal, handler, unsafeBitCast(trampoline, to: GCallback.self))
}

/// `void (*)(GObject *, double, double, gpointer)` — GtkGestureClick's "pressed" (n_press, x, y).
@discardableResult
func onPressed(_ instance: UnsafeMutableRawPointer?, _ handler: @escaping (Int32, Double, Double) -> Void) -> gulong {
    let trampoline: @convention(c) (UnsafeMutableRawPointer?, Int32, Double, Double, UnsafeMutableRawPointer?) -> Void = { _, n, x, y, data in
        (unbox(data) as (Int32, Double, Double) -> Void)(n, x, y)
    }
    return connect(instance, "pressed", handler, unsafeBitCast(trampoline, to: GCallback.self))
}

/// GtkEventControllerKey's "key-pressed": (keyval, keycode, state) → handled.
@discardableResult
func onKeyPressed(_ instance: UnsafeMutableRawPointer?, _ handler: @escaping (UInt32, UInt32, GdkModifierType) -> Bool) -> gulong {
    let trampoline: @convention(c) (UnsafeMutableRawPointer?, guint, guint, GdkModifierType, UnsafeMutableRawPointer?) -> gboolean = { _, keyval, keycode, state, data in
        (unbox(data) as (UInt32, UInt32, GdkModifierType) -> Bool)(keyval, keycode, state) ? 1 : 0
    }
    return connect(instance, "key-pressed", handler, unsafeBitCast(trampoline, to: GCallback.self))
}

/// GtkEventControllerKey's "modifiers": (state) → handled.
@discardableResult
func onModifiers(_ instance: UnsafeMutableRawPointer?, _ handler: @escaping (GdkModifierType) -> Void) -> gulong {
    let trampoline: @convention(c) (UnsafeMutableRawPointer?, GdkModifierType, UnsafeMutableRawPointer?) -> gboolean = { _, state, data in
        (unbox(data) as (GdkModifierType) -> Void)(state)
        return 0
    }
    return connect(instance, "modifiers", handler, unsafeBitCast(trampoline, to: GCallback.self))
}

// MARK: - Timers and idle

private final class SourceBox {
    let body: () -> Bool
    init(_ body: @escaping () -> Bool) { self.body = body }
}

/// Run `body` every `milliseconds` on the GTK main loop while it answers true.
@discardableResult
func every(milliseconds: UInt32, _ body: @escaping () -> Bool) -> guint {
    let data = Unmanaged.passRetained(SourceBox(body)).toOpaque()
    let callback: GSourceFunc = { data in
        Unmanaged<SourceBox>.fromOpaque(data!).takeUnretainedValue().body() ? 1 : 0
    }
    let destroy: GDestroyNotify = { data in Unmanaged<SourceBox>.fromOpaque(data!).release() }
    return g_timeout_add_full(G_PRIORITY_DEFAULT, milliseconds, callback, data, destroy)
}

/// Run `body` once, the next time the main loop is idle.
func idle(_ body: @escaping () -> Void) {
    let data = Unmanaged.passRetained(SourceBox { body(); return false }).toOpaque()
    let callback: GSourceFunc = { data in
        Unmanaged<SourceBox>.fromOpaque(data!).takeUnretainedValue().body() ? 1 : 0
    }
    let destroy: GDestroyNotify = { data in Unmanaged<SourceBox>.fromOpaque(data!).release() }
    g_idle_add_full(G_PRIORITY_DEFAULT_IDLE, callback, data, destroy)
}

// MARK: - Widgets

func label(_ text: String, css: [String] = []) -> Widget {
    let w = gtk_label_new(text)!
    gtk_label_set_xalign(OpaquePointer(w), 0)
    gtk_label_set_ellipsize(OpaquePointer(w), PANGO_ELLIPSIZE_END)
    for c in css { gtk_widget_add_css_class(w, c) }
    return w
}

func box(_ orientation: GtkOrientation, spacing: Int32 = 0, css: [String] = []) -> Widget {
    let w = gtk_box_new(orientation, spacing)!
    for c in css { gtk_widget_add_css_class(w, c) }
    return w
}

func append(_ container: Widget, _ child: Widget) {
    gtk_box_append(cast(raw(container)), child)
}

func button(icon: String? = nil, label text: String? = nil, tooltip: String? = nil, css: [String] = [], _ action: @escaping () -> Void) -> Widget {
    let w: Widget
    if let icon, text == nil {
        w = gtk_button_new_from_icon_name(icon)
    } else {
        w = gtk_button_new_with_label(text ?? "")
    }
    if let tooltip { gtk_widget_set_tooltip_text(w, tooltip) }
    for c in css { gtk_widget_add_css_class(w, c) }
    on(raw(w), "clicked", action)
    return w
}

/// Take `w` out of its container the way the container expects. GtkPaned keeps its
/// own pointers to its children, so a bare `gtk_widget_unparent` would leave it
/// pointing at a widget that may be freed next.
func detach(_ w: Widget) {
    guard let parent = gtk_widget_get_parent(w) else { return }
    if g_type_check_instance_is_a(cast(raw(parent)), gtk_paned_get_type()) != 0 {
        if gtk_paned_get_start_child(OpaquePointer(parent)) == w {
            gtk_paned_set_start_child(OpaquePointer(parent), nil)
        } else if gtk_paned_get_end_child(OpaquePointer(parent)) == w {
            gtk_paned_set_end_child(OpaquePointer(parent), nil)
        }
    } else if g_type_check_instance_is_a(cast(raw(parent)), gtk_box_get_type()) != 0 {
        gtk_box_remove(cast(raw(parent)), w)
    } else {
        gtk_widget_unparent(w)
    }
}

/// Remove every child of a GtkBox.
func clear(_ container: Widget) {
    while let child = gtk_widget_get_first_child(container) {
        gtk_box_remove(cast(raw(container)), child)
    }
}

func setVisible(_ w: Widget, _ visible: Bool) { gtk_widget_set_visible(w, visible ? 1 : 0) }

func expand(_ w: Widget, h: Bool = false, v: Bool = false) {
    gtk_widget_set_hexpand(w, h ? 1 : 0)
    gtk_widget_set_vexpand(w, v ? 1 : 0)
}

/// GTK's string helpers: a C string to a Swift string, freeing it with g_free.
func takeString(_ pointer: UnsafeMutablePointer<CChar>?) -> String? {
    guard let pointer else { return nil }
    defer { g_free(pointer) }
    return String(cString: pointer)
}
