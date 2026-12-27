/// A value kept while the app runs, shared by every view that names the same key.
@preconcurrency @MainActor @propertyWrapper public struct SceneStorage<Value> {
    private let stored: Stored<Value>

    public init(wrappedValue: Value, _ key: String) {
        stored = Stored(key) {
            SceneValues.values[key] as? Value ?? wrappedValue
        } save: { value in
            MainThread.require(for: "@SceneStorage was set")
            SceneValues.values[key] = value
        }
    }
    public init<Wrapped>(_ key: String) where Value == Wrapped? { self.init(wrappedValue: nil, key) }

    public var wrappedValue: Value {
        get {
            stored.read()
            return stored.load()
        }
        nonmutating set { stored.save(newValue) }
    }
    public var projectedValue: Binding<Value> { stored.binding }
}

@MainActor private enum SceneValues { static var values: [String: Any] = [:] }
