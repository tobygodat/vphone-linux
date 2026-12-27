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
