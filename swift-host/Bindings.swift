import Observation

extension Binding {
    public init<Wrapped>(_ base: Binding<Wrapped>) where Value == Wrapped? {
        self.init(get: { base.wrappedValue }, set: { if let value = $0 { base.wrappedValue = value } })
    }

    /// Nil while the value is nil. The last value stands in if the binding is read after that.
    public init?(_ base: Binding<Value?>) {
        guard var last = base.wrappedValue else { return nil }
        self.init(get: {
            last = base.wrappedValue ?? last
            return last
        }, set: { base.wrappedValue = $0 })
    }
}

/// `$model.name` is a binding to `model.name`.
@preconcurrency @MainActor @dynamicMemberLookup @propertyWrapper public struct Bindable<Value> {
    public var wrappedValue: Value

    public init(wrappedValue: Value) where Value: AnyObject & Observable { self.wrappedValue = wrappedValue }
    public init(_ wrappedValue: Value) where Value: AnyObject & Observable { self.wrappedValue = wrappedValue }
    public init(projectedValue: Bindable<Value>) where Value: AnyObject & Observable { self = projectedValue }

    public var projectedValue: Bindable<Value> { self }

    public subscript<Subject>(dynamicMember path: ReferenceWritableKeyPath<Value, Subject>) -> Binding<Subject> where Value: AnyObject {
        let object = wrappedValue
        return Binding(get: { object[keyPath: path] }, set: { object[keyPath: path] = $0 }, source: object, path: path, seen: nil)
    }
}

extension ForEach {
    /// A row's binding finds its element by position. A removed row keeps its last value until it is gone.
    public init<Data: MutableCollection & RandomAccessCollection, ID: Hashable>(
        _ data: Binding<Data>, id: KeyPath<Data.Element, ID>, @ViewBuilder content: @escaping (Binding<Data.Element>) -> Group
    ) {
        let values = data.wrappedValue
        let rows = values.indices.map { index in
            let last = values[index]
            return (id: last[keyPath: id], element: Binding<Data.Element>(
                get: { data.wrappedValue.indices.contains(index) ? data.wrappedValue[index] : last },
                set: { if data.wrappedValue.indices.contains(index) { data.wrappedValue[index] = $0 } }
            ))
        }
        self.init(rows, id: \.id) { content($0.element) }
    }

    public init<Data: MutableCollection & RandomAccessCollection>(
        _ data: Binding<Data>, @ViewBuilder content: @escaping (Binding<Data.Element>) -> Group
    ) where Data.Element: Identifiable {
        self.init(data, id: \.id, content: content)
    }
}

extension List {
    public init<Data: MutableCollection & RandomAccessCollection, ID: Hashable>(
        _ data: Binding<Data>, id: KeyPath<Data.Element, ID>, @ViewBuilder rowContent: @escaping (Binding<Data.Element>) -> Group
    ) {
        self.init { ForEach(data, id: id, content: rowContent) }
    }

    public init<Data: MutableCollection & RandomAccessCollection>(
        _ data: Binding<Data>, @ViewBuilder rowContent: @escaping (Binding<Data.Element>) -> Group
    ) where Data.Element: Identifiable {
        self.init { ForEach(data, content: rowContent) }
    }
}
