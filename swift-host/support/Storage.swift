import Foundation
@_spi(Storage) import SwiftUI

/// A value kept in UserDefaults. A missing key reads as the default given here, which is not written.
/// UserDefaults is in full Foundation, so only apps that name AppStorage get this file.
@propertyWrapper public struct AppStorage<Value> {
    private let stored: Stored<Value>

    /// `find` reads the value the way UserDefaults converts stored values to its type.
    private init(
        _ key: String, _ store: UserDefaults?, _ fallback: Value,
        find: @escaping (UserDefaults) -> Value?, change: @escaping (UserDefaults, Value) -> Void
    ) {
        let store = store ?? .standard
        stored = Stored(key, in: store) {
            store.object(forKey: key) == nil ? fallback : find(store) ?? fallback
        } save: {
            change(store, $0)
        }
    }

    public var wrappedValue: Value {
        get {
            let stored = stored
            if Thread.isMainThread { MainActor.assumeIsolated { stored.read() } }
            return stored.load()
        }
        nonmutating set { stored.save(newValue) }
    }

    @preconcurrency @MainActor public var projectedValue: Binding<Value> { stored.binding }
}

extension AppStorage {
    /// Nothing here moves or hides a tab, so nothing is stored.
    public init(_ key: String, store: UserDefaults? = nil) where Value == TabViewCustomization {
        self.init(key, store, TabViewCustomization(), find: { _ in nil }, change: { _, _ in })
    }

    public init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == Bool {
        self.init(key, store, wrappedValue, find: { $0.bool(forKey: key) }, change: { $0.set($1, forKey: key) })
    }

    public init(_ key: String, store: UserDefaults? = nil) where Value == Bool? {
        self.init(key, store, nil, find: { $0.bool(forKey: key) }, change: { $0.set($1, forKey: key) })
    }

    public init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == Int {
        self.init(key, store, wrappedValue, find: { $0.integer(forKey: key) }, change: { $0.set($1, forKey: key) })
    }

    public init(_ key: String, store: UserDefaults? = nil) where Value == Int? {
        self.init(key, store, nil, find: { $0.integer(forKey: key) }, change: { $0.set($1, forKey: key) })
    }

    public init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == Double {
        self.init(key, store, wrappedValue, find: { $0.double(forKey: key) }, change: { $0.set($1, forKey: key) })
    }

    public init(_ key: String, store: UserDefaults? = nil) where Value == Double? {
        self.init(key, store, nil, find: { $0.double(forKey: key) }, change: { $0.set($1, forKey: key) })
    }

    public init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == String {
        self.init(key, store, wrappedValue, find: { $0.string(forKey: key) }, change: { $0.set($1, forKey: key) })
    }

    public init(_ key: String, store: UserDefaults? = nil) where Value == String? {
        self.init(key, store, nil, find: { $0.string(forKey: key) }, change: { $0.set($1, forKey: key) })
    }

    public init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == URL {
        self.init(key, store, wrappedValue, find: { $0.savedURL(key) }, change: { $0.set($1.absoluteString, forKey: key) })
    }

    public init(_ key: String, store: UserDefaults? = nil) where Value == URL? {
        self.init(key, store, nil, find: { $0.savedURL(key) }, change: { $0.set($1?.absoluteString, forKey: key) })
    }

    public init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == Data {
        self.init(key, store, wrappedValue, find: { $0.data(forKey: key) }, change: { $0.set($1, forKey: key) })
    }

    public init(_ key: String, store: UserDefaults? = nil) where Value == Data? {
        self.init(key, store, nil, find: { $0.data(forKey: key) }, change: { $0.set($1, forKey: key) })
    }

    public init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == Date {
        self.init(key, store, wrappedValue, find: { $0.object(forKey: key) as? Date }, change: { $0.set($1, forKey: key) })
    }

    public init(_ key: String, store: UserDefaults? = nil) where Value == Date? {
        self.init(key, store, nil, find: { $0.object(forKey: key) as? Date }, change: { $0.set($1, forKey: key) })
    }

    public init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil)
        where Value: RawRepresentable, Value.RawValue == Int {
        self.init(key, store, wrappedValue, find: { Value(rawValue: $0.integer(forKey: key)) }, change: { $0.set($1.rawValue, forKey: key) })
    }

    public init<Raw: RawRepresentable>(_ key: String, store: UserDefaults? = nil)
        where Value == Raw?, Raw.RawValue == Int {
        self.init(key, store, nil, find: { Raw(rawValue: $0.integer(forKey: key)) }, change: { $0.set($1?.rawValue, forKey: key) })
    }

    public init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil)
        where Value: RawRepresentable, Value.RawValue == String {
        self.init(key, store, wrappedValue, find: { $0.string(forKey: key).flatMap { Value(rawValue: $0) } }, change: { $0.set($1.rawValue, forKey: key) })
    }

    public init<Raw: RawRepresentable>(_ key: String, store: UserDefaults? = nil)
        where Value == Raw?, Raw.RawValue == String {
        self.init(key, store, nil, find: { $0.string(forKey: key).flatMap { Raw(rawValue: $0) } }, change: { $0.set($1?.rawValue, forKey: key) })
    }
}

private extension UserDefaults {
    /// Foundation on Linux reads a stored string as a file path.
    func savedURL(_ key: String) -> URL? { string(forKey: key).flatMap { URL(string: $0) } ?? url(forKey: key) }
}
