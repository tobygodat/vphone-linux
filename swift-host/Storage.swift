/// A value kept in UserDefaults. A missing key reads as the default given here, which is not written.
///
/// UserDefaults is in full Foundation, which most apps never load. So everything that touches it is compiled into the
/// apps that use it, and the host only holds the two closures.
@propertyWrapper public final class AppStorage<Value> {
    private let read: () -> Value
    private let write: (Value) -> Void

    public init(_read read: @escaping () -> Value, _write write: @escaping (Value) -> Void) {
        self.read = read
        self.write = write
    }

    /// `find` reads the value in the way UserDefaults converts stored values to its type.
    @_alwaysEmitIntoClient public convenience init(
        _key key: String, _ store: UserDefaults?, default fallback: Value,
        _find find: @escaping (UserDefaults) -> Value?, _change change: @escaping (UserDefaults, Value) -> Void
    ) {
        let store = store ?? .standard
        self.init(
            _read: { store.object(forKey: key) == nil ? fallback : find(store) ?? fallback },
            _write: { change(store, $0) })
    }

    public var wrappedValue: Value {
        get { read() }
        set { write(newValue) }
    }

    @MainActor public var projectedValue: Binding<Value> {
        Binding(get: { self.wrappedValue }, set: { self.wrappedValue = $0 })
    }
}

extension AppStorage {
    @_alwaysEmitIntoClient public convenience init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == Bool {
        self.init(_key: key, store, default: wrappedValue, _find: { $0.bool(forKey: key) }, _change: { $0.set($1, forKey: key) })
    }

    @_alwaysEmitIntoClient public convenience init(_ key: String, store: UserDefaults? = nil) where Value == Bool? {
        self.init(_key: key, store, default: nil, _find: { $0.bool(forKey: key) }, _change: { $0.set($1, forKey: key) })
    }

    @_alwaysEmitIntoClient public convenience init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == Int {
        self.init(_key: key, store, default: wrappedValue, _find: { $0.integer(forKey: key) }, _change: { $0.set($1, forKey: key) })
    }

    @_alwaysEmitIntoClient public convenience init(_ key: String, store: UserDefaults? = nil) where Value == Int? {
        self.init(_key: key, store, default: nil, _find: { $0.integer(forKey: key) }, _change: { $0.set($1, forKey: key) })
    }

    @_alwaysEmitIntoClient public convenience init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == Double {
        self.init(_key: key, store, default: wrappedValue, _find: { $0.double(forKey: key) }, _change: { $0.set($1, forKey: key) })
    }

    @_alwaysEmitIntoClient public convenience init(_ key: String, store: UserDefaults? = nil) where Value == Double? {
        self.init(_key: key, store, default: nil, _find: { $0.double(forKey: key) }, _change: { $0.set($1, forKey: key) })
    }

    @_alwaysEmitIntoClient public convenience init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == String {
        self.init(_key: key, store, default: wrappedValue, _find: { $0.string(forKey: key) }, _change: { $0.set($1, forKey: key) })
    }

    @_alwaysEmitIntoClient public convenience init(_ key: String, store: UserDefaults? = nil) where Value == String? {
        self.init(_key: key, store, default: nil, _find: { $0.string(forKey: key) }, _change: { $0.set($1, forKey: key) })
    }

    @_alwaysEmitIntoClient public convenience init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == URL {
        self.init(_key: key, store, default: wrappedValue, _find: { $0._url(key) }, _change: { $0.set($1.absoluteString, forKey: key) })
    }

    @_alwaysEmitIntoClient public convenience init(_ key: String, store: UserDefaults? = nil) where Value == URL? {
        self.init(_key: key, store, default: nil, _find: { $0._url(key) }, _change: { $0.set($1?.absoluteString, forKey: key) })
    }

    @_alwaysEmitIntoClient public convenience init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == Data {
        self.init(_key: key, store, default: wrappedValue, _find: { $0.data(forKey: key) }, _change: { $0.set($1, forKey: key) })
    }

    @_alwaysEmitIntoClient public convenience init(_ key: String, store: UserDefaults? = nil) where Value == Data? {
        self.init(_key: key, store, default: nil, _find: { $0.data(forKey: key) }, _change: { $0.set($1, forKey: key) })
    }

    @_alwaysEmitIntoClient public convenience init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == Date {
        self.init(_key: key, store, default: wrappedValue, _find: { $0.object(forKey: key) as? Date }, _change: { $0.set($1, forKey: key) })
    }

    @_alwaysEmitIntoClient public convenience init(_ key: String, store: UserDefaults? = nil) where Value == Date? {
        self.init(_key: key, store, default: nil, _find: { $0.object(forKey: key) as? Date }, _change: { $0.set($1, forKey: key) })
    }

    @_alwaysEmitIntoClient public convenience init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil)
        where Value: RawRepresentable, Value.RawValue == Int {
        self.init(_key: key, store, default: wrappedValue, _find: { Value(rawValue: $0.integer(forKey: key)) }, _change: { $0.set($1.rawValue, forKey: key) })
    }

    @_alwaysEmitIntoClient public convenience init<Raw: RawRepresentable>(_ key: String, store: UserDefaults? = nil)
        where Value == Raw?, Raw.RawValue == Int {
        self.init(_key: key, store, default: nil, _find: { Raw(rawValue: $0.integer(forKey: key)) }, _change: { $0.set($1?.rawValue, forKey: key) })
    }

    @_alwaysEmitIntoClient public convenience init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil)
        where Value: RawRepresentable, Value.RawValue == String {
        self.init(_key: key, store, default: wrappedValue, _find: { $0.string(forKey: key).flatMap { Value(rawValue: $0) } }, _change: { $0.set($1.rawValue, forKey: key) })
    }

    @_alwaysEmitIntoClient public convenience init<Raw: RawRepresentable>(_ key: String, store: UserDefaults? = nil)
        where Value == Raw?, Raw.RawValue == String {
        self.init(_key: key, store, default: nil, _find: { $0.string(forKey: key).flatMap { Raw(rawValue: $0) } }, _change: { $0.set($1?.rawValue, forKey: key) })
    }
}

extension UserDefaults {
    /// Foundation on Linux reads a stored string as a file path.
    @_alwaysEmitIntoClient func _url(_ key: String) -> URL? { string(forKey: key).flatMap { URL(string: $0) } ?? url(forKey: key) }
}

/// A value kept while the app runs, shared by every view that names the same key.
@MainActor @propertyWrapper public final class SceneStorage<Value> {
    private let key: String
    private let fallback: Value

    public init(wrappedValue: Value, _ key: String) {
        self.key = key
        fallback = wrappedValue
    }
    public convenience init<Wrapped>(_ key: String) where Value == Wrapped? { self.init(wrappedValue: nil, key) }

    public var wrappedValue: Value {
        get { SceneValues.values[key] as? Value ?? fallback }
        set { SceneValues.values[key] = newValue }
    }
    public var projectedValue: Binding<Value> { Binding(get: { self.wrappedValue }, set: { self.wrappedValue = $0 }) }
}

@MainActor private enum SceneValues { static var values: [String: Any] = [:] }
