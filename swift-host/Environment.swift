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
        case reduceMotion, reduceTransparency, voiceOver, differentiateWithoutColor, presentation
    }

    /// Never changes, so two values with the same storage are equal.
    final class Storage {
        fileprivate let values: [Slot: Any]
        fileprivate init(_ values: [Slot: Any]) { self.values = values }
    }

    nonisolated(unsafe) private static let empty = Storage([:])
    private(set) var storage = Self.empty

    public init() {}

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
    @MainActor public var editMode: Binding<EditMode>? {
        get { self[.editMode, default: nil] }
        set { self[.editMode, default: nil] = newValue }
    }

    /// Closes the screen that holds the view. Nil on the first screen, where there is nothing to close.
    var close: (@MainActor () -> Void)? {
        get { self[.presentation, default: nil] }
        set { self[.presentation, default: nil] = newValue }
    }
    public var isPresented: Bool { close != nil }
    @MainActor public var dismiss: DismissAction { DismissAction(close: close) }
    @MainActor public var presentationMode: Binding<PresentationMode> {
        let mode = PresentationMode(close: close)
        return Binding(get: { mode }, set: { _ in })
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

@MainActor public struct DismissAction {
    fileprivate let close: (@MainActor () -> Void)?
    public func callAsFunction() { close?() }
}

public struct PresentationMode {
    fileprivate let close: (@MainActor () -> Void)?
    public var isPresented: Bool { close != nil }
    @MainActor public mutating func dismiss() { close?() }
}

/// Without a handler, opening a URL would leave the app, so nothing happens on its screen.
@MainActor public struct OpenURLAction: Sendable {
    public struct Result: Sendable {
        let isAccepted: Bool
        public static let handled = Result(isAccepted: true)
        public static let discarded = Result(isAccepted: false)
        public static let systemAction = Result(isAccepted: true)
        public static func systemAction(_ url: URL) -> Result { systemAction }
    }

    private let handler: @MainActor (URL) -> Result
    public nonisolated init(handler: @escaping @MainActor (URL) -> Result) { self.handler = handler }
    public func callAsFunction(_ url: URL) { _ = handler(url) }
    public func callAsFunction(_ url: URL, completion: @escaping (Bool) -> Void) { completion(handler(url).isAccepted) }
}

/// Reads a value that a view further out passed down. The host fills it in just before each body.
@MainActor @propertyWrapper public final class Environment<Value>: StateProperty {
    private let read: (EnvironmentValues) -> Value
    private var values = EnvironmentValues()

    public init(_ path: KeyPath<EnvironmentValues, Value>) { read = { $0[keyPath: path] } }

    public init(_ type: Value.Type) where Value: AnyObject & Observable {
        read = { values in
            guard let object = values.object(type) else {
                fatalError("No Observable object of type \(type) found. A View.environment(_:) for \(type) may be missing as an ancestor of this view.")
            }
            return object
        }
    }

    public init<Object: AnyObject & Observable>(_ type: Object.Type) where Value == Object? { read = { $0.object(type) } }

    func attach(to previous: AnyObject?, in tree: ViewTree) -> AnyObject {
        values = tree.environment
        return self
    }

    public var wrappedValue: Value { read(values) }
}

@MainActor @propertyWrapper public final class EnvironmentObject<Object: ObservableObject>: StateProperty {
    private var object: Object?

    public init() {}

    func attach(to previous: AnyObject?, in tree: ViewTree) -> AnyObject {
        object = tree.environment.object(Object.self)
        return self
    }

    public var wrappedValue: Object {
        guard let object else {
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
            var environment = tree.environment
            change(&environment)
            return tree.with(environment) { tree.render(self) }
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
