// Foundation on Linux has none of these. Objects of the host that tell about their changes keep an `_Observers`.

public struct NSKeyValueObservingOptions: OptionSet, Sendable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let new = Self(rawValue: 1), old = Self(rawValue: 2), initial = Self(rawValue: 4), prior = Self(rawValue: 8)
}

public enum NSKeyValueChange: UInt, Sendable { case setting = 1, insertion, removal, replacement }

public struct NSKeyValueChangeKey: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let kindKey = Self(rawValue: "kind"), newKey = Self(rawValue: "new"), oldKey = Self(rawValue: "old")
    public static let indexesKey = Self(rawValue: "indexes"), notificationIsPriorKey = Self(rawValue: "notificationIsPrior")
}

public struct NSKeyValueObservedChange<Value> {
    public typealias Kind = NSKeyValueChange
    public let kind: Kind
    public let newValue: Value?
    public let oldValue: Value?
    public let isPrior: Bool

    @_spi(Resources) public init(kind: Kind, newValue: Value?, oldValue: Value?, isPrior: Bool) {
        (self.kind, self.newValue, self.oldValue, self.isPrior) = (kind, newValue, oldValue, isPrior)
    }
}

/// Ends when it is invalidated or let go.
public final class NSKeyValueObservation: NSObject, @unchecked Sendable {
    private var stop: (@Sendable () -> Void)?
    @_spi(Resources) public init(_ stop: @escaping @Sendable () -> Void) { self.stop = stop }
    public func invalidate() {
        stop?()
        stop = nil
    }
    deinit { stop?() }
}

/// Who wants to hear of an object's changes. Each remembers the value that it saw last, so the object only says that
/// something may have changed.
@_spi(Resources) @MainActor public final class _Observers {
    private var all: [Int: () -> Void] = [:]
    private var next = 0

    public init() {}

    public func add<Object: AnyObject, Value>(
        to object: Object, _ path: KeyPath<Object, Value>, _ options: NSKeyValueObservingOptions,
        _ tell: @escaping (Object, NSKeyValueObservedChange<Value>) -> Void
    ) -> NSKeyValueObservation {
        func change(_ old: Value?, _ new: Value?, isPrior: Bool = false) -> NSKeyValueObservedChange<Value> {
            .init(kind: .setting, newValue: options.contains(.new) ? new : nil, oldValue: options.contains(.old) ? old : nil, isPrior: isPrior)
        }
        var last = object[keyPath: path]
        let number = next
        next += 1
        all[number] = { [weak object] in
            guard let object else { return }
            let now = object[keyPath: path], old = last
            guard !Self.isSame(old, now) else { return }
            last = now
            if options.contains(.prior) { tell(object, change(old, nil, isPrior: true)) }
            tell(object, change(old, now))
        }
        if options.contains(.initial) { tell(object, change(nil, last)) }
        return NSKeyValueObservation { [weak self] in onMain { self?.all[number] = nil } }
    }

    public func tell() {
        for number in all.keys.sorted() { all[number]?() }
    }

    public nonisolated static func isSame<Value>(_ a: Value, _ b: Value) -> Bool {
        guard let a = a as? any Equatable else { return !(b is any Equatable) }
        func open<A: Equatable>(_ a: A) -> Bool { (b as? A).map { $0 == a } ?? false }
        return open(a)
    }
}
