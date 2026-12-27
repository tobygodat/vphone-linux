import Combine

/// A stored property that a view connects to its place in the tree before its body runs.
@MainActor protocol StateProperty {
    /// Gets the object that this property returned for the last view in the same place, and returns the one to keep.
    func attach(to previous: AnyObject?, in tree: ViewTree) -> AnyObject
}

@MainActor private protocol ModelProperty: StateProperty {
    func install()
}

@MainActor func installRootModels(_ root: any View) {
    guard !(root is any CustomReflectable) else { return }
    for property in Mirror(reflecting: root).children {
        (property.value as? any ModelProperty)?.install()
    }
}

@MainActor @propertyWrapper public final class State<Value>: StateProperty {
    private final class Cell: Source {
        var value: Value
        init(_ value: Value) { self.value = value }

        func set(_ new: Value) {
            guard !Inputs.of(Value.self).isSame(value, new) else { return }
            value = new
            changed()
        }
    }

    private enum Place { case none, root, view }
    private var cell: Cell
    private var place: Place

    public init(wrappedValue: Value) {
        cell = Cell(wrappedValue)
        place = Host.buildingRoot ? .root : .none
        if place == .none && !Host.buildingBody {
            Host.unsupported = "Declare @State on the root View or a child built in its body."
        }
    }

    public convenience init(initialValue: Value) {
        self.init(wrappedValue: initialValue)
    }

    func attach(to previous: AnyObject?, in tree: ViewTree) -> AnyObject {
        if previous === cell { return cell }
        guard place != .view else {
            Host.unsupported = "Cannot reuse a child with @State. Construct a fresh view at each position."
            return cell
        }
        place = .view
        if let previous {
            guard let stored = previous as? Cell else {
                Host.unsupported = "Inconsistent @State type for a child view."
                return cell
            }
            cell = stored
        }
        return cell
    }

    private var storage: Cell {
        if place == .none {
            Host.unsupported = "Use @State only as a stored view property after initialization."
        }
        return cell
    }

    public var wrappedValue: Value {
        get {
            let cell = storage
            cell.read()
            return cell.value
        }
        set { storage.set(newValue) }
    }

    /// Passing on `$value` does not read it. Whoever gets the binding does.
    public var projectedValue: Binding<Value> {
        let cell = storage
        return Binding(get: {
            cell.read()
            return cell.value
        }, set: { cell.set($0) }, source: cell, path: nil, seen: cell.value)
    }
}

@MainActor @propertyWrapper public final class StateObject<Object: ObservableObject>: ModelProperty {
    private final class Cell {
        let object: Object
        var watch: Watch?
        init(_ object: Object) { self.object = object }
    }

    private nonisolated(unsafe) let make: () -> Object
    private var cell: Cell?

    public nonisolated init(wrappedValue make: @autoclosure @escaping () -> Object) { self.make = make }

    fileprivate func install() { cell = Cell(make()) }

    func attach(to previous: AnyObject?, in tree: ViewTree) -> AnyObject {
        let cell = previous as? Cell ?? cell ?? Cell(make())
        if cell.watch == nil { cell.watch = tree.watch(cell.object) }
        self.cell = cell
        return cell
    }

    public var wrappedValue: Object {
        if let cell { return cell.object }
        Host.unsupported = "Use @StateObject only as a stored view property after initialization."
        return make()
    }

    public var projectedValue: ObservedObject<Object>.Wrapper { ObservedObject<Object>.Wrapper(object: wrappedValue) }
}

/// The parent view owns the model. This view reads the one it was given and redraws with it.
@MainActor @propertyWrapper public struct ObservedObject<Object: ObservableObject>: StateProperty {
    /// `$model.name` is a binding to `model.name`.
    @MainActor @dynamicMemberLookup public struct Wrapper {
        let object: Object

        public subscript<Value>(dynamicMember path: ReferenceWritableKeyPath<Object, Value>) -> Binding<Value> {
            Binding(get: { object[keyPath: path] }, set: { object[keyPath: path] = $0 },
                    source: object, path: path, seen: object[keyPath: path])
        }
    }

    public var wrappedValue: Object

    public init(wrappedValue: Object) { self.wrappedValue = wrappedValue }
    public init(initialValue: Object) { self.init(wrappedValue: initialValue) }

    func attach(to previous: AnyObject?, in tree: ViewTree) -> AnyObject {
        if let watch = previous as? Watch, watch.object === wrappedValue { return watch }
        return tree.watch(wrappedValue)
    }

    public var projectedValue: Wrapper { Wrapper(object: wrappedValue) }
}

@MainActor @propertyWrapper public struct Binding<Value>: Comparing {
    private let getValue: () -> Value
    private let setValue: (Value) -> Void
    /// The state or model behind the binding and its value back then, for telling whether a view got the same binding.
    private var source: AnyObject?
    private var path: AnyKeyPath?
    private var seen: Value?

    public init(get: @escaping () -> Value, set: @escaping (Value) -> Void) {
        getValue = get
        setValue = set
    }

    init(get: @escaping () -> Value, set: @escaping (Value) -> Void, source: AnyObject, path: AnyKeyPath?, seen: Value) {
        self.init(get: get, set: set)
        (self.source, self.path, self.seen) = (source, path, seen)
    }

    public static func constant(_ value: Value) -> Self {
        Self(get: { value }, set: { _ in })
    }

    func isSame(as other: Self) -> Bool {
        guard let source, source === other.source, path == other.path, let seen, let last = other.seen else { return false }
        return Inputs.of(Value.self).isSame(seen, last)
    }

    public var wrappedValue: Value {
        get { Reading.part == .result ? Reading.track(getValue) : getValue() }
        nonmutating set { setValue(newValue) }
    }
    public var projectedValue: Self { self }
}
