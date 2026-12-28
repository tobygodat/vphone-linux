/// Whether a view is being built now, so that a property may take new values.
@_spi(Storage) @MainActor public var isBuildingView: Bool { Reading.record != nil }

/// Runs the work when an action has ended, before views are built again, for as long as the object it returns lives.
@_spi(Storage) @MainActor public func whenActionsEnd(_ work: @escaping () -> Void) -> AnyObject {
    let end = ActionEnd(work)
    end.watch()
    return end
}

private final class ActionEnd: Outside {
    private let work: () -> Void
    init(_ work: @escaping () -> Void) { self.work = work }
    override func look() -> Bool {
        work()
        return false
    }
}

/// The part that @SceneStorage and @AppStorage share.
@_spi(Storage) @MainActor public final class Stored<Value>: StateProperty, Comparing {
    private final class Cell: Outside {
        let key: String
        let place: AnyObject?
        let load: () -> Value
        var last: Value

        init(_ key: String, _ place: AnyObject?, _ load: @escaping () -> Value) {
            (self.key, self.place, self.load, last) = (key, place, load, load())
        }

        override func look() -> Bool {
            let value = load()
            defer { last = value }
            return !Inputs.matches(last, value)
        }
    }

    private let key: String
    private nonisolated(unsafe) let place: AnyObject?
    private lazy var cell = Cell(key, place, load)
    public nonisolated(unsafe) let load: () -> Value
    public nonisolated(unsafe) let save: (Value) -> Void

    /// The place is the object that holds the values, if there can be several.
    public nonisolated init(
        _ key: String, in place: AnyObject? = nil, load: @escaping () -> Value, save: @escaping (Value) -> Void
    ) {
        self.key = key
        self.place = place
        self.load = load
        self.save = save
    }

    /// A view with one of these runs again whenever its parent does, as on Apple.
    func isSame(as other: Stored) -> Bool { false }

    func attach(to previous: AnyObject?, in tree: ViewTree) -> AnyObject {
        if let previous = previous as? Cell, previous.key == key, previous.place === place { cell = previous }
        return cell
    }

    /// The view that is being built runs again when the value changes.
    public func read() { cell.watch() }

    public var binding: Binding<Value> {
        let cell = cell
        return Binding(get: {
            cell.watch()
            return cell.load()
        }, set: save, source: cell, path: nil, seen: cell.load())
    }
}
