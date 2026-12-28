import FoundationEssentials

// Every app links this file and Screens.swift, because ViewTree and Views name what is in them. Environment.swift,
// Preferences.swift, Changes.swift and Stored.swift hold the rest, which only apps that use it need.

public enum EditMode: Hashable, Sendable {
    case inactive, transient, active
    public var isEditing: Bool { self != .inactive }
}

/// Holds what the views of one screen share, such as whether its lists are being edited.
final class ScreenScope { var editing: Source? }

/// What a view passes down to everything inside it. Unset values read as an iPhone in portrait.
public struct EnvironmentValues {
    enum Slot: Hashable {
        case key(ObjectIdentifier)
        case object(ObjectIdentifier)
        case builtIn(BuiltIn)
    }

    enum BuiltIn {
        case isEnabled, colorScheme, colorSchemeContrast, font, lineLimit, locale, calendar, timeZone, layoutDirection
        case horizontalSizeClass, verticalSizeClass, scenePhase, dynamicTypeSize, displayScale, editMode, openURL
        case reduceMotion, reduceTransparency, voiceOver, differentiateWithoutColor, presentation, buttonMaker, menu, menuMaker, toggleMaker, fieldMaker, redaction, search, searchBar, searchScopes, hidesLabels
        case pickerStyle, tabViewStyle, tabLevel, tabAccessory, accessoryPlacement, pageDots, pageBackground, textAlignment, scrollEnabled, scrollRules, refreshes, dismissesKeyboard
    }

    /// Never changes, so two values with the same storage are equal.
    final class Storage {
        let values: [Slot: Any]
        init(_ values: [Slot: Any]) { self.values = values }

        @MainActor func isSame(as other: Storage) -> Bool {
            guard self !== other else { return true }
            guard values.count == other.values.count else { return false }
            for (slot, value) in values {
                guard let other = other.values[slot], Self.matches(value, other) else { return false }
            }
            return true
        }

        #if VPHONE_HOT
        /// The same check as `Inputs.checkObjects`, for models that a view passes down.
        @MainActor func checkObjects(of last: Storage) {
            for (slot, value) in values {
                guard let old = last.values[slot], Inputs.isAppClass(type(of: value)), Inputs.isAppClass(type(of: old)) else { continue }
                if value as AnyObject !== old as AnyObject { Inputs.reportNewObject(type(of: value)) }
            }
        }
        #endif

        @MainActor private static func matches<T>(_ value: T, _ other: Any) -> Bool {
            type(of: other) == T.self && Inputs.matches(value, other as! T)
        }
    }

    nonisolated(unsafe) private static let empty = Storage([:])
    var storage = Self.empty

    public init() {}
    init(_ storage: Storage) { self.storage = storage }

    subscript<Value>(slot: Slot, default fallback: @autoclosure () -> Value) -> Value {
        get {
            // Casting a missing value to an optional type would give nil instead of the default.
            guard let value = storage.values[slot] else { return fallback() }
            return value as? Value ?? fallback()
        }
        set {
            var values = storage.values
            values[slot] = .some(newValue as Any)
            storage = Storage(values)
        }
    }

    subscript<Value>(builtIn: BuiltIn, default fallback: @autoclosure () -> Value) -> Value {
        get { self[.builtIn(builtIn), default: fallback()] }
        set { self[.builtIn(builtIn), default: fallback()] = newValue }
    }

    public var isEnabled: Bool { get { self[.isEnabled, default: true] } set { self[.isEnabled, default: true] = newValue } }
    public var colorScheme: ColorScheme { get { self[.colorScheme, default: .light] } set { self[.colorScheme, default: .light] = newValue } }

    /// Closes the screen that holds the view. Nil on the first screen, where there is nothing to close.
    var close: Close? {
        get { self[.presentation, default: nil] }
        set { self[.presentation, default: nil] = newValue }
    }
    var toggleMaker: ToggleMaker? {
        get { self[.toggleMaker, default: nil] }
        set { self[.toggleMaker, default: nil] = newValue }
    }
    var fieldMaker: FieldMaker? {
        get { self[.fieldMaker, default: nil] }
        set { self[.fieldMaker, default: nil] = newValue }
    }
    var menuMaker: MenuMaker? {
        get { self[.menuMaker, default: nil] }
        set { self[.menuMaker, default: nil] = newValue }
    }
    var buttonMaker: ButtonMaker? {
        get { self[.buttonMaker, default: nil] }
        set { self[.buttonMaker, default: nil] = newValue }
    }
    var hidesLabels: Bool {
        get { self[.hidesLabels, default: false] }
        set { self[.hidesLabels, default: false] = newValue }
    }
    var searchBar: SearchBar? {
        get { self[.searchBar, default: nil] }
        set { self[.searchBar, default: nil] = newValue }
    }
    /// The menu whose items are being built.
    var menu: OpenMenu? {
        get { self[.menu, default: nil] }
        set { self[.menu, default: nil] = newValue }
    }
}

/// Stays the same object for as long as the screen is open, so that the screen's views need not run again.
@MainActor final class Close {
    fileprivate(set) var action: () -> Void = {}

    func callAsFunction() {
        MainThread.require(for: "A screen was dismissed")
        action()
    }
}

/// What the environment holds for one property of one view on screen.
@MainActor class EnvironmentReader {
    /// Returns whether the property reads as something else now.
    func take(_ values: EnvironmentValues, in tree: ViewTree) -> Bool { false }
}

extension Group {
    /// Changes the environment inside. Finished nodes hold no views that could read it.
    func environment(_ change: @escaping (inout EnvironmentValues) -> Void) -> Group {
        guard case .deferred = content else { return self }
        return Group { tree in
            var values = tree.environment
            Reading.track { change(&values) }
            // Equal values keep the storage of the last build, so that the views inside can be skipped.
            return tree.keep { (last: EnvironmentValues.Storage?) in
                #if VPHONE_HOT
                if let last, tree.isRedrawing {
                    values.storage.checkObjects(of: last)
                    return values.storage
                }
                #endif
                return if let last, last.isSame(as: values.storage) { last } else { values.storage }
            } _: { storage in
                tree.with(EnvironmentValues(storage)) { tree.render(self) }
            }
        }
    }

    /// A screen that `dismiss` closes.
    func closing(_ action: @escaping () -> Void) -> Group {
        Group { tree in
            tree.keep { (last: Close?) in
                let close = last ?? Close()
                close.action = action
                return close
            } _: { close in
                tree.render(environment { $0.close = close })
            }
        }
    }
}

/// What `.badge` puts on a tab or at the end of a row.
struct Badge {
    let text: String
    var count: Int?
    /// The accessibility value on a tab, which reads a count as "3 items".
    var onTab: Badge { Badge(text: text, spoken: count.map { "\($0) item" + ($0 == 1 ? "" : "s") }) }
    private(set) var spoken: String?

    init(text: String, count: Int? = nil) { (self.text, self.count) = (text, count) }
    private init(text: String, spoken: String?) { (self.text, self.spoken) = (text, spoken) }
}

/// Builds the toggles below a `.toggleStyle`.
@MainActor final class FieldMaker {
    let make: (@escaping () -> Node) -> Group
    init(_ make: @escaping (@escaping () -> Node) -> Group) { self.make = make }
}
@MainActor final class ToggleMaker {
    let make: (Group, Binding<Bool>) -> Group
    init(_ make: @escaping (Group, Binding<Bool>) -> Group) { self.make = make }
}

public protocol PreferenceKey {
    associatedtype Value
    static var defaultValue: Value { get }
    static func reduce(value: inout Value, nextValue: () -> Value)
}

extension PreferenceKey where Value: ExpressibleByNilLiteral {
    public static var defaultValue: Value { nil }
}

/// The values that views have written so far, joined in view order.
struct PreferenceValues {
    private struct Entry {
        let value: Any
        let add: (inout PreferenceValues) -> Void
    }
    private var values: [ObjectIdentifier: Entry] = [:]

    subscript<Key: PreferenceKey>(key: Key.Type) -> Key.Value? {
        get { values[ObjectIdentifier(key)]?.value as? Key.Value }
        set { values[ObjectIdentifier(key)] = newValue.map { value in Entry(value: value) { $0.add(value, for: key) } } }
    }

    /// Joins what a whole view wrote behind these.
    mutating func add(_ others: PreferenceValues) {
        if values.isEmpty { return values = others.values }
        for entry in others.values.values { entry.add(&self) }
    }

    mutating func add<Key: PreferenceKey>(_ value: Key.Value, for key: Key.Type) {
        guard var joined = self[key] else { return self[key] = value }
        Key.reduce(value: &joined) { value }
        self[key] = joined
    }
}

@_silgen_name("swift_host_rest") private func restHost() -> Int32

/// The `.task` actions that have not ended.
@MainActor final class RunningTasks {
    var count = 0
    var cancelled: [Task<Void, Never>] = []

    /// Runs what they can do now, without waiting for clocks. Returns whether anything ran.
    func rest() -> Bool {
        guard count > 0 else { return false }
        let ran = cancel()
        return restHost() != 0 || ran
    }

    /// Cancels the tasks of the views that left, and runs what each does then.
    @discardableResult func cancel() -> Bool {
        var ran = false
        while !cancelled.isEmpty {
            cancelled.removeFirst().cancel()
            if restHost() != 0 { ran = true }
        }
        return ran
    }
}

/// A value kept outside the views, such as one in UserDefaults, which other code can change without a word.
/// So each build first looks at the ones that views have read.
@MainActor class Outside: Source {
    private struct Entry { weak var value: Outside? }
    private static var watched: [Entry] = []
    private var isWatched = false

    final func watch() {
        read()
        guard !isWatched else { return }
        isWatched = true
        _ = look()
        Self.watched.append(Entry(value: self))
    }

    /// Notes the current value. Returns whether it is another one than last time.
    func look() -> Bool { false }

    static func lookAll() {
        guard !watched.isEmpty else { return }
        watched.removeAll { $0.value == nil }
        for entry in watched {
            if let value = entry.value, value.look() { value.changed() }
        }
    }
}
