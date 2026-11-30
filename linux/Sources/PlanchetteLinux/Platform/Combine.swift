import Foundation

// The part of Combine that `AppState` uses: `ObservableObject` and `@Published`.
// Every write to a `@Published` property calls the owner's `objectWillChange`
// handlers, which is all the GTK views need to know: "redraw from the state".

/// Collects the handlers of one observable object.
final class ObservableObjectPublisher {
    private var handlers: [UUID: () -> Void] = [:]

    @discardableResult
    func sink(_ handler: @escaping () -> Void) -> UUID {
        let id = UUID()
        handlers[id] = handler
        return id
    }

    func cancel(_ id: UUID) { handlers[id] = nil }

    func send() {
        for handler in handlers.values { handler() }
    }
}

protocol ObservableObject: AnyObject {
    var objectWillChange: ObservableObjectPublisher { get }
}

private var publishers: [ObjectIdentifier: ObservableObjectPublisher] = [:]
private let publishersLock = NSLock()

extension ObservableObject {
    /// One publisher per object, kept beside it: the shared sources declare no
    /// stored property for it, as Combine synthesizes one on macOS.
    var objectWillChange: ObservableObjectPublisher {
        publishersLock.lock(); defer { publishersLock.unlock() }
        let key = ObjectIdentifier(self)
        if let existing = publishers[key] { return existing }
        let made = ObservableObjectPublisher()
        publishers[key] = made
        return made
    }
}

@propertyWrapper
struct Published<Value> {
    private var value: Value

    init(wrappedValue: Value) { value = wrappedValue }

    @available(*, unavailable, message: "@Published is only available on properties of classes")
    var wrappedValue: Value {
        get { fatalError() }
        set { fatalError() }
    }

    static subscript<Owner: ObservableObject>(
        _enclosingInstance owner: Owner,
        wrapped wrappedKeyPath: ReferenceWritableKeyPath<Owner, Value>,
        storage storageKeyPath: ReferenceWritableKeyPath<Owner, Published<Value>>
    ) -> Value {
        get { owner[keyPath: storageKeyPath].value }
        set {
            owner.objectWillChange.send()
            owner[keyPath: storageKeyPath].value = newValue
        }
    }
}
