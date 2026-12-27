import Foundation
import SwiftUI

/// A value kept in UserDefaults. A missing key reads as the default given here, which is not written.
/// UserDefaults is in full Foundation, so only apps that name AppStorage get this file.
@propertyWrapper public final class AppStorage<Value> {
    private let read: () -> Value
    private let write: (Value) -> Void

    /// `find` reads the value the way UserDefaults converts stored values to its type.
    private init(
        _ key: String, _ store: UserDefaults?, _ fallback: Value,
        find: @escaping (UserDefaults) -> Value?, change: @escaping (UserDefaults, Value) -> Void
    ) {
        let store = store ?? .standard
        read = { store.object(forKey: key) == nil ? fallback : find(store) ?? fallback }
        write = { change(store, $0) }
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
    public convenience init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == Bool {
        self.init(key, store, wrappedValue, find: { $0.bool(forKey: key) }, change: { $0.set($1, forKey: key) })
    }

    public convenience init(_ key: String, store: UserDefaults? = nil) where Value == Bool? {
        self.init(key, store, nil, find: { $0.bool(forKey: key) }, change: { $0.set($1, forKey: key) })
    }

    public convenience init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == Int {
        self.init(key, store, wrappedValue, find: { $0.integer(forKey: key) }, change: { $0.set($1, forKey: key) })
    }

    public convenience init(_ key: String, store: UserDefaults? = nil) where Value == Int? {
        self.init(key, store, nil, find: { $0.integer(forKey: key) }, change: { $0.set($1, forKey: key) })
    }

    public convenience init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == Double {
        self.init(key, store, wrappedValue, find: { $0.double(forKey: key) }, change: { $0.set($1, forKey: key) })
    }

    public convenience init(_ key: String, store: UserDefaults? = nil) where Value == Double? {
        self.init(key, store, nil, find: { $0.double(forKey: key) }, change: { $0.set($1, forKey: key) })
    }

    public convenience init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == String {
        self.init(key, store, wrappedValue, find: { $0.string(forKey: key) }, change: { $0.set($1, forKey: key) })
    }

    public convenience init(_ key: String, store: UserDefaults? = nil) where Value == String? {
        self.init(key, store, nil, find: { $0.string(forKey: key) }, change: { $0.set($1, forKey: key) })
    }

    public convenience init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == URL {
        self.init(key, store, wrappedValue, find: { $0.savedURL(key) }, change: { $0.set($1.absoluteString, forKey: key) })
    }

    public convenience init(_ key: String, store: UserDefaults? = nil) where Value == URL? {
        self.init(key, store, nil, find: { $0.savedURL(key) }, change: { $0.set($1?.absoluteString, forKey: key) })
    }

    public convenience init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == Data {
        self.init(key, store, wrappedValue, find: { $0.data(forKey: key) }, change: { $0.set($1, forKey: key) })
    }

    public convenience init(_ key: String, store: UserDefaults? = nil) where Value == Data? {
        self.init(key, store, nil, find: { $0.data(forKey: key) }, change: { $0.set($1, forKey: key) })
    }

    public convenience init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == Date {
        self.init(key, store, wrappedValue, find: { $0.object(forKey: key) as? Date }, change: { $0.set($1, forKey: key) })
    }

    public convenience init(_ key: String, store: UserDefaults? = nil) where Value == Date? {
        self.init(key, store, nil, find: { $0.object(forKey: key) as? Date }, change: { $0.set($1, forKey: key) })
    }

    public convenience init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil)
        where Value: RawRepresentable, Value.RawValue == Int {
        self.init(key, store, wrappedValue, find: { Value(rawValue: $0.integer(forKey: key)) }, change: { $0.set($1.rawValue, forKey: key) })
    }

    public convenience init<Raw: RawRepresentable>(_ key: String, store: UserDefaults? = nil)
        where Value == Raw?, Raw.RawValue == Int {
        self.init(key, store, nil, find: { Raw(rawValue: $0.integer(forKey: key)) }, change: { $0.set($1?.rawValue, forKey: key) })
    }

    public convenience init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil)
        where Value: RawRepresentable, Value.RawValue == String {
        self.init(key, store, wrappedValue, find: { $0.string(forKey: key).flatMap { Value(rawValue: $0) } }, change: { $0.set($1.rawValue, forKey: key) })
    }

    public convenience init<Raw: RawRepresentable>(_ key: String, store: UserDefaults? = nil)
        where Value == Raw?, Raw.RawValue == String {
        self.init(key, store, nil, find: { $0.string(forKey: key).flatMap { Raw(rawValue: $0) } }, change: { $0.set($1?.rawValue, forKey: key) })
    }
}

private extension UserDefaults {
    /// Foundation on Linux reads a stored string as a file path.
    func savedURL(_ key: String) -> URL? { string(forKey: key).flatMap { URL(string: $0) } ?? url(forKey: key) }
}
