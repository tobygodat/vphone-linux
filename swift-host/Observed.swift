import Combine

/// The parent view owns the model. This view reads the one it was given and redraws with it.
@MainActor @propertyWrapper public struct ObservedObject<Object: ObservableObject> {
    /// `$model.name` is a binding to `model.name`.
    @MainActor @dynamicMemberLookup public struct Wrapper {
        let object: Object

        public subscript<Value>(dynamicMember path: ReferenceWritableKeyPath<Object, Value>) -> Binding<Value> {
            Binding(get: { object[keyPath: path] }, set: { object[keyPath: path] = $0 })
        }
    }

    public var wrappedValue: Object

    public init(wrappedValue: Object) { self.wrappedValue = wrappedValue }
    public init(initialValue: Object) { self.init(wrappedValue: initialValue) }

    public var projectedValue: Wrapper { Wrapper(object: wrappedValue) }
}
