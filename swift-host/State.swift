import Combine

/// A stored property that a view connects to its place in the tree before its body runs.
@MainActor protocol StateProperty {
    /// Gets the object that this property returned for the last view in the same place, and returns the one to keep.
    func attach(to previous: AnyObject?, in tree: ViewTree) -> AnyObject
    /// Runs once on the root view, when the app makes it.
    func install()
    /// The property for another view made from the same value, such as each button of one style.
    func fresh() -> Self
    /// Whether it belongs to a view on screen, or did. The app may show the same value again, or in two places.
    var isTaken: Bool { get }
}

/// A property wrapper of the app's own, with state inside that belongs to the view. `update` runs before each body of that
/// view, once the state inside is connected.
@preconcurrency @MainActor public protocol DynamicProperty {
    mutating func update()
}

extension DynamicProperty {
    public mutating func update() {}
}

extension StateProperty {
    func fresh() -> Self { self }
    var isTaken: Bool { false }
    func install() {}
}

@preconcurrency @MainActor @propertyWrapper public final class State<Value>: StateProperty, Comparing {
    private final class Cell: Source {
        var value: Value
        private var owner: Reader?
        private var ownerReads = false
        init(_ value: Value) { self.value = value }

        func belong(to record: Record) {
            if owner?.record !== record { owner = record.watcher }
        }

        /// Reads through the view that declares the state count for that view, whoever makes them, until it goes away.
        func readFromOwner() {
            MainThread.require(for: "@State was read")
            guard let record = Reading.record else { return }
            if let owner { ownerReads = ownerReads || owner.record != nil }
            if owner?.record !== record { read() }
        }

        func set(_ new: Value) {
            MainThread.require(for: "@State was set")
            guard !Inputs.isSame(value, new) else { return }
            #if VPHONE_EVENTUALLY
            Motion.willChange()
            #endif
            value = new
            if ownerReads, let owner, Reading.part == .result || Reading.record == nil || Reading.record !== owner.record {
                Changes.shared.add(owner)
            }
            changed()
        }
    }

    private let initial: Value
    private var cell: Cell
    private(set) var isTaken = false

    public init(wrappedValue: Value) {
        initial = wrappedValue
        cell = Cell(wrappedValue)
    }

    public convenience init(initialValue: Value) {
        self.init(wrappedValue: initialValue)
    }

    /// Another first value runs the body again, as on Apple, although the state keeps the value it has.
    func isSame(as other: State) -> Bool { Inputs.matches(initial, other.initial) }

    func fresh() -> State { State(wrappedValue: initial) }

    func attach(to previous: AnyObject?, in tree: ViewTree) -> AnyObject {
        defer { cell.belong(to: Reading.record!) }
        if previous === cell { return cell }
        isTaken = true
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
        if !isTaken {
            Host.unsupported = "Use @State only as a stored view property after initialization."
        }
        return cell
    }

    public var wrappedValue: Value {
        get {
            let cell = storage
            cell.readFromOwner()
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

@preconcurrency @MainActor @propertyWrapper public final class StateObject<Object: ObservableObject>: StateProperty {
    private final class Cell {
        let object: Object
        var watch: Watch?
        init(_ object: Object) { self.object = object }
    }

    private nonisolated(unsafe) let make: () -> Object
    private var cell: Cell?
    private(set) var isTaken = false

    public nonisolated init(wrappedValue make: @autoclosure @escaping () -> Object) { self.make = make }

    func install() { cell = Cell(make()) }
    func fresh() -> StateObject { StateObject(wrappedValue: self.make()) }

    func attach(to previous: AnyObject?, in tree: ViewTree) -> AnyObject {
        let cell = previous as? Cell ?? cell ?? Cell(make())
        if cell.watch == nil { cell.watch = tree.watch(cell.object) }
        (self.cell, isTaken) = (cell, true)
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
@preconcurrency @MainActor @propertyWrapper public struct ObservedObject<ObjectType: ObservableObject>: StateProperty {
    /// `$model.name` is a binding to `model.name`.
    @preconcurrency @MainActor @dynamicMemberLookup public struct Wrapper {
        let object: ObjectType

        public subscript<Value>(dynamicMember path: ReferenceWritableKeyPath<ObjectType, Value>) -> Binding<Value> {
            Binding(get: { object[keyPath: path] }, set: { object[keyPath: path] = $0 },
                    source: object, path: path, seen: object[keyPath: path])
        }
    }

    public var wrappedValue: ObjectType

    public init(wrappedValue: ObjectType) { self.wrappedValue = wrappedValue }
    public init(initialValue: ObjectType) { self.init(wrappedValue: initialValue) }

    func attach(to previous: AnyObject?, in tree: ViewTree) -> AnyObject {
        if let watch = previous as? Watch, watch.object === wrappedValue { return watch }
        return tree.watch(wrappedValue)
    }

    public var projectedValue: Wrapper { Wrapper(object: wrappedValue) }
}

@preconcurrency @MainActor @dynamicMemberLookup @propertyWrapper public struct Binding<Value>: Comparing {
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

    public init(projectedValue: Binding<Value>) { self = projectedValue }

    /// Pass no `seen` when whoever reads the binding hears of every change by itself.
    init(get: @escaping () -> Value, set: @escaping (Value) -> Void, source: AnyObject?, path: AnyKeyPath?, seen: Value?) {
        self.init(get: get, set: set)
        (self.source, self.path, self.seen) = (source, path, seen)
    }

    public static func constant(_ value: Value) -> Self {
        Self(get: { value }, set: { _ in })
    }

    func isSame(as other: Self) -> Bool {
        guard let source, source === other.source, path == other.path else { return false }
        guard let seen, let last = other.seen else { return seen == nil && other.seen == nil }
        return Inputs.matches(seen, last)
    }

    public var wrappedValue: Value {
        get { Reading.part == .result ? Reading.track(getValue) : getValue() }
        nonmutating set { setValue(newValue) }
    }
    public var projectedValue: Self { self }

    #if VPHONE_EVENTUALLY
    /// The same binding, with something around each change.
    func setting(_ around: @escaping (() -> Void) -> Void) -> Self {
        Self(get: getValue, set: { value in around { setValue(value) } }, source: source, path: path, seen: seen)
    }
    #endif

    public subscript<Subject>(dynamicMember path: WritableKeyPath<Value, Subject>) -> Binding<Subject> {
        // A path through an object can lead to other values while the object stays the same.
        let source = path is ReferenceWritableKeyPath<Value, Subject> ? nil : source
        return Binding<Subject>(get: { getValue()[keyPath: path] }, set: {
            var value = getValue()
            value[keyPath: path] = $0
            setValue(value)
        }, source: source, path: self.path.map { $0.appending(path: path) } ?? path,
           seen: source == nil ? nil : seen?[keyPath: path])
    }
}
