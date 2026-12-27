import FoundationEssentials
import Observation

public protocol EnvironmentKey {
    associatedtype Value
    static var defaultValue: Value { get }
}

/// What a view passes down to everything inside it. Unset values read as an iPhone in portrait.
public struct EnvironmentValues {
    fileprivate enum Slot: Hashable {
        case key(ObjectIdentifier)
        case object(ObjectIdentifier)
        case builtIn(BuiltIn)
    }

    fileprivate enum BuiltIn {
        case isEnabled, colorScheme, colorSchemeContrast, font, lineLimit, locale, calendar, timeZone, layoutDirection
        case horizontalSizeClass, verticalSizeClass, scenePhase, dynamicTypeSize, displayScale, editMode, openURL
        case reduceMotion, reduceTransparency, voiceOver, differentiateWithoutColor, presentation, buttonMaker, menu, redaction, search, searchBar, hidesLabels
    }

    /// Never changes, so two values with the same storage are equal.
    final class Storage {
        fileprivate let values: [Slot: Any]
        fileprivate init(_ values: [Slot: Any]) { self.values = values }

        @MainActor fileprivate func isSame(as other: Storage) -> Bool {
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
    private(set) var storage = Self.empty

    public init() {}
    fileprivate init(_ storage: Storage) { self.storage = storage }

    private subscript<Value>(slot: Slot, default fallback: @autoclosure () -> Value) -> Value {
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

    private subscript<Value>(builtIn: BuiltIn, default fallback: @autoclosure () -> Value) -> Value {
        get { self[.builtIn(builtIn), default: fallback()] }
        set { self[.builtIn(builtIn), default: fallback()] = newValue }
    }

    public subscript<Key: EnvironmentKey>(key: Key.Type) -> Key.Value {
        get { self[.key(ObjectIdentifier(key)), default: key.defaultValue] }
        set { self[.key(ObjectIdentifier(key)), default: key.defaultValue] = newValue }
    }

    func object<Object: AnyObject>(_ type: Object.Type) -> Object? {
        storage.values[.object(ObjectIdentifier(type))] as? Object
    }

    mutating func set<Object: AnyObject>(_ object: Object?) {
        var values = storage.values
        values[.object(ObjectIdentifier(Object.self))] = object
        storage = Storage(values)
    }

    public var isEnabled: Bool { get { self[.isEnabled, default: true] } set { self[.isEnabled, default: true] = newValue } }
    public var colorScheme: ColorScheme { get { self[.colorScheme, default: .light] } set { self[.colorScheme, default: .light] = newValue } }
    public var colorSchemeContrast: ColorSchemeContrast { self[.colorSchemeContrast, default: .standard] }
    public var font: Font? { get { self[.font, default: nil] } set { self[.font, default: nil] = newValue } }
    public var lineLimit: Int? { get { self[.lineLimit, default: nil] } set { self[.lineLimit, default: nil] = newValue } }
    public var locale: Locale { get { self[.locale, default: .current] } set { self[.locale, default: .current] = newValue } }
    public var calendar: Calendar { get { self[.calendar, default: .current] } set { self[.calendar, default: .current] = newValue } }
    public var timeZone: TimeZone { get { self[.timeZone, default: .current] } set { self[.timeZone, default: .current] = newValue } }
    public var layoutDirection: LayoutDirection {
        get { self[.layoutDirection, default: .leftToRight] }
        set { self[.layoutDirection, default: .leftToRight] = newValue }
    }
    public var horizontalSizeClass: UserInterfaceSizeClass? {
        get { self[.horizontalSizeClass, default: .compact] }
        set { self[.horizontalSizeClass, default: .compact] = newValue }
    }
    public var verticalSizeClass: UserInterfaceSizeClass? {
        get { self[.verticalSizeClass, default: .regular] }
        set { self[.verticalSizeClass, default: .regular] = newValue }
    }
    public var scenePhase: ScenePhase { get { self[.scenePhase, default: .active] } set { self[.scenePhase, default: .active] = newValue } }
    public var dynamicTypeSize: DynamicTypeSize {
        get { self[.dynamicTypeSize, default: .large] }
        set { self[.dynamicTypeSize, default: .large] = newValue }
    }
    public var displayScale: Double { get { self[.displayScale, default: 3] } set { self[.displayScale, default: 3] = newValue } }
    public var pixelLength: Double { 1 / displayScale }
    public var openURL: OpenURLAction {
        get { self[.openURL, default: OpenURLAction { _ in .systemAction }] }
        set { self[.openURL, default: newValue] = newValue }
    }
    public var accessibilityReduceMotion: Bool { self[.reduceMotion, default: false] }
    public var accessibilityReduceTransparency: Bool { self[.reduceTransparency, default: false] }
    public var accessibilityVoiceOverEnabled: Bool { self[.voiceOver, default: false] }
    public var accessibilityDifferentiateWithoutColor: Bool { self[.differentiateWithoutColor, default: false] }
    @preconcurrency @MainActor public var editMode: Binding<EditMode>? {
        get { self[.editMode, default: nil] }
        set { self[.editMode, default: nil] = newValue }
    }

    /// Closes the screen that holds the view. Nil on the first screen, where there is nothing to close.
    var close: Close? {
        get { self[.presentation, default: nil] }
        set { self[.presentation, default: nil] = newValue }
    }
    public var redactionReasons: RedactionReasons {
        get { self[.redaction, default: []] }
        set { self[.redaction, default: []] = newValue }
    }
    var hidesLabels: Bool {
        get { self[.hidesLabels, default: false] }
        set { self[.hidesLabels, default: false] = newValue }
    }
    var search: (isActive: Bool, close: () -> Void)? {
        get { self[.search, default: nil] }
        set { self[.search, default: nil] = newValue }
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
    var buttonMaker: ButtonMaker? {
        get { self[.buttonMaker, default: nil] }
        set { self[.buttonMaker, default: nil] = newValue }
    }
    public var isPresented: Bool { close != nil }
    @preconcurrency @MainActor public var dismiss: DismissAction { DismissAction(close: close) }
    @preconcurrency @MainActor public var presentationMode: Binding<PresentationMode> {
        let mode = PresentationMode(close: close)
        return Binding(get: { mode }, set: { _ in }, source: close, path: nil, seen: mode)
    }
}

public enum ColorScheme: Hashable, Sendable, CaseIterable { case light, dark }
public enum ColorSchemeContrast: Hashable, Sendable, CaseIterable { case standard, increased }
public enum LayoutDirection: Hashable, Sendable, CaseIterable { case leftToRight, rightToLeft }
public enum UserInterfaceSizeClass: Hashable, Sendable { case compact, regular }
public enum ScenePhase: Hashable, Comparable, Sendable { case background, inactive, active }
public enum DynamicTypeSize: Hashable, Comparable, Sendable, CaseIterable {
    case xSmall, small, medium, large, xLarge, xxLarge, xxxLarge
    case accessibility1, accessibility2, accessibility3, accessibility4, accessibility5
    public var isAccessibilitySize: Bool { self >= .accessibility1 }
}
public enum EditMode: Hashable, Sendable {
    case inactive, transient, active
    public var isEditing: Bool { self != .inactive }
}

/// Stays the same object for as long as the screen is open, so that the screen's views need not run again.
@MainActor final class Close {
    fileprivate(set) var action: () -> Void = {}

    func callAsFunction() {
        MainThread.require(for: "A screen was dismissed")
        action()
    }
}

@preconcurrency @MainActor public struct DismissAction {
    fileprivate let close: Close?
    public func callAsFunction() { close?() }
}

public struct PresentationMode {
    fileprivate let close: Close?
    public var isPresented: Bool { close != nil }
    @preconcurrency @MainActor public mutating func dismiss() { close?() }
}

/// Without a handler, opening a URL would leave the app, so nothing happens on its screen.
@preconcurrency @MainActor public struct OpenURLAction: Sendable {
    public struct Result: Sendable {
        let isAccepted: Bool
        public static let handled = Result(isAccepted: true)
        public static let discarded = Result(isAccepted: false)
        public static let systemAction = Result(isAccepted: true)
        public static func systemAction(_ url: URL) -> Result { systemAction }
    }

    private let handler: @MainActor (URL) -> Result
    public nonisolated init(handler: @escaping @MainActor (URL) -> Result) { self.handler = handler }
    public func callAsFunction(_ url: URL) { _ = open(url) }
    public func callAsFunction(_ url: URL, completion: @escaping (Bool) -> Void) { completion(open(url).isAccepted) }

    private func open(_ url: URL) -> Result {
        MainThread.require(for: "A URL was opened")
        return handler(url)
    }
}

/// What the environment holds for one property of one view on screen.
@MainActor class EnvironmentReader {
    /// Returns whether the property reads as something else now.
    func take(_ values: EnvironmentValues, in tree: ViewTree) -> Bool { false }
}

/// Reads a value that a view further out passed down. The view runs again when that value changes, also if its
/// body does not use it, as on Apple.
@preconcurrency @MainActor @propertyWrapper public final class Environment<Value>: StateProperty, Comparing {
    private final class Reader: EnvironmentReader {
        let isSame: (EnvironmentValues, EnvironmentValues) -> Bool
        var values: EnvironmentValues

        init(_ isSame: @escaping (EnvironmentValues, EnvironmentValues) -> Bool, _ values: EnvironmentValues) {
            (self.isSame, self.values) = (isSame, values)
        }

        override func take(_ values: EnvironmentValues, in tree: ViewTree) -> Bool {
            defer { self.values = values }
            return !isSame(self.values, values)
        }
    }

    private let path: AnyKeyPath?
    private let read: (EnvironmentValues) -> Value
    private let isSame: (EnvironmentValues, EnvironmentValues) -> Bool
    private var reader: Reader?

    public init(_ path: KeyPath<EnvironmentValues, Value>) {
        self.path = path
        read = { $0[keyPath: path] }
        isSame = { Inputs.matches($0[keyPath: path], $1[keyPath: path]) }
    }

    public init(_ type: Value.Type) where Value: AnyObject & Observable {
        path = nil
        read = { values in
            guard let object = values.object(type) else {
                fatalError("No Observable object of type \(type) found. A View.environment(_:) for \(type) may be missing as an ancestor of this view.")
            }
            return object
        }
        isSame = { $0.object(type) === $1.object(type) }
    }

    public init<Object: AnyObject & Observable>(_ type: Object.Type) where Value == Object? {
        path = nil
        read = { $0.object(type) }
        isSame = { $0.object(type) === $1.object(type) }
    }

    private init(copying other: Environment) { (path, read, isSame) = (other.path, other.read, other.isSame) }
    func fresh() -> Environment { Environment(copying: self) }

    func isSame(as other: Environment) -> Bool { path == other.path }

    func attach(to previous: AnyObject?, in tree: ViewTree) -> AnyObject {
        let reader = Reader(isSame, tree.environment)
        self.reader = reader
        return reader
    }

    public var wrappedValue: Value { read(reader?.values ?? EnvironmentValues()) }
}

@preconcurrency @MainActor @propertyWrapper public final class EnvironmentObject<Object: ObservableObject>: StateProperty {
    private final class Reader: EnvironmentReader {
        private(set) var object: Object?
        private var watch: Watch?

        override func take(_ values: EnvironmentValues, in tree: ViewTree) -> Bool {
            let new = values.object(Object.self)
            guard new !== object else { return false }
            object = new
            watch = new.map { tree.watch($0) }
            return true
        }
    }

    private var reader: Reader?

    public init() {}
    func fresh() -> EnvironmentObject { EnvironmentObject() }

    func attach(to previous: AnyObject?, in tree: ViewTree) -> AnyObject {
        let reader = previous as? Reader ?? Reader()
        _ = reader.take(tree.environment, in: tree)
        self.reader = reader
        return reader
    }

    public var wrappedValue: Object {
        guard let object = reader?.object else {
            fatalError("No ObservableObject of type \(Object.self) found. A View.environmentObject(_:) for \(Object.self) may be missing as an ancestor of this view.")
        }
        return object
    }

    public var projectedValue: ObservedObject<Object>.Wrapper { ObservedObject<Object>.Wrapper(object: wrappedValue) }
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

extension View {
    public func environment<Value>(_ path: WritableKeyPath<EnvironmentValues, Value>, _ value: Value) -> some View {
        group.environment { $0[keyPath: path] = value }
    }
    public func environment<Object: AnyObject & Observable>(_ object: Object?) -> some View { group.environment { $0.set(object) } }
    public func environmentObject<Object: ObservableObject>(_ object: Object) -> some View { group.environment { $0.set(object) } }
    public func transformEnvironment<Value>(
        _ path: WritableKeyPath<EnvironmentValues, Value>, transform: @escaping (inout Value) -> Void
    ) -> some View {
        group.environment { transform(&$0[keyPath: path]) }
    }
}
