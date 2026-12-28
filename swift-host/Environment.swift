import FoundationEssentials
import Observation

public protocol EnvironmentKey {
    associatedtype Value
    static var defaultValue: Value { get }
}

extension EnvironmentValues {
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

    public var colorSchemeContrast: ColorSchemeContrast { self[.colorSchemeContrast, default: .standard] }
    public var font: Font? { get { self[.font, default: nil] } set { self[.font, default: nil] = newValue } }
    public var multilineTextAlignment: TextAlignment {
        get { self[.textAlignment, default: .leading] }
        set { self[.textAlignment, default: .leading] = newValue }
    }
    public var isScrollEnabled: Bool { get { self[.scrollEnabled, default: true] } set { self[.scrollEnabled, default: true] = newValue } }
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
    /// Inactive until the first screen is there, as recorded in LaunchPhase. Apps that never read it don't build that screen twice.
    public var scenePhase: ScenePhase {
        get { self[.scenePhase, default: Self.firstPhase()] }
        set { self[.scenePhase, default: .active] = newValue }
    }
    private static func firstPhase() -> ScenePhase {
        guard !ViewTree.isAwake else { return .active }
        MainActor.assumeIsolated { ViewTree.wake = { tree in tree.changeEnvironment { $0.scenePhase = .active } } }
        return .inactive
    }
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
    public var _accessibilityReduceMotion: Bool { get { accessibilityReduceMotion } set { self[.reduceMotion, default: false] = newValue } }
    public var accessibilityReduceTransparency: Bool { self[.reduceTransparency, default: false] }
    public var accessibilityVoiceOverEnabled: Bool { self[.voiceOver, default: false] }
    public var accessibilityDifferentiateWithoutColor: Bool { self[.differentiateWithoutColor, default: false] }
    @preconcurrency @MainActor public var editMode: Binding<EditMode>? {
        get { self[.editMode, default: nil] }
        set { self[.editMode, default: nil] = newValue }
    }

    public var isPresented: Bool { close != nil }
    @preconcurrency @MainActor public var dismiss: DismissAction { DismissAction(close: close) }
    @preconcurrency @MainActor public var presentationMode: Binding<PresentationMode> {
        let mode = PresentationMode(close: close)
        return Binding(get: { mode }, set: { _ in }, source: close, path: nil, seen: mode)
    }
}

public enum ColorSchemeContrast: Hashable, Sendable, CaseIterable { case standard, increased }
public enum LayoutDirection: Hashable, Sendable, CaseIterable { case leftToRight, rightToLeft }
public enum UserInterfaceSizeClass: Hashable, Sendable { case compact, regular }
public enum ScenePhase: Hashable, Comparable, Sendable { case background, inactive, active }
public enum DynamicTypeSize: Hashable, Comparable, Sendable, CaseIterable {
    case xSmall, small, medium, large, xLarge, xxLarge, xxxLarge
    case accessibility1, accessibility2, accessibility3, accessibility4, accessibility5
    public var isAccessibilitySize: Bool { self >= .accessibility1 }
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
    /// Finds a value that belongs to the place of the view, where nothing above it sets one.
    private var find: ((ViewTree) -> Value?)?
    private var found: Value?
    private var reader: Reader?

    convenience init(_ path: KeyPath<EnvironmentValues, Value>, find: @escaping (ViewTree) -> Value?) {
        self.init(path)
        self.find = find
    }

    @_disfavoredOverload public init(_ path: KeyPath<EnvironmentValues, Value>) {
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

    private init(copying other: Environment) { (path, read, isSame, find) = (other.path, other.read, other.isSame, other.find) }
    func fresh() -> Environment { Environment(copying: self) }

    func isSame(as other: Environment) -> Bool { path == other.path }

    func attach(to previous: AnyObject?, in tree: ViewTree) -> AnyObject {
        let reader = Reader(isSame, tree.environment)
        (self.reader, found) = (reader, find?(tree))
        return reader
    }

    public var wrappedValue: Value { found ?? read(reader?.values ?? EnvironmentValues()) }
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

extension View {
    public func environment<Value>(_ path: WritableKeyPath<EnvironmentValues, Value>, _ value: Value) -> some View {
        guard let size = value as? DynamicTypeSize, path == \EnvironmentValues.dynamicTypeSize else {
            return group.environment { $0[keyPath: path] = value }
        }
        return typeSize { _ in size }
    }
    public func environment(_ path: WritableKeyPath<EnvironmentValues, TextAlignment>, _ value: TextAlignment) -> some View {
        let inside = group.environment { $0[keyPath: path] = value }
        return path == \.multilineTextAlignment ? inside.multilineTextAlignment(value).group : inside
    }
    public func environment<Object: AnyObject & Observable>(_ object: Object?) -> some View { group.environment { $0.set(object) } }
    public func environmentObject<Object: ObservableObject>(_ object: Object) -> some View { group.environment { $0.set(object) } }
    public func transformEnvironment<Value>(
        _ path: WritableKeyPath<EnvironmentValues, Value>, transform: @escaping (inout Value) -> Void
    ) -> some View {
        guard path == \EnvironmentValues.dynamicTypeSize else { return group.environment { transform(&$0[keyPath: path]) } }
        return typeSize { size in
            var value = size as! Value
            transform(&value)
            return value as! DynamicTypeSize
        }
    }

    /// The size for the views inside that read it, and for the drawing of their texts.
    func typeSize(_ choose: @escaping (DynamicTypeSize) -> DynamicTypeSize) -> Group {
        let inside = group
        return Group { tree in
            let outer = tree.environment.dynamicTypeSize, size = choose(outer)
            guard size != outer else { return tree.render(inside) }
            return tree.render(inside.environment { $0.dynamicTypeSize = size }.modify {
                if $0.typeSize == nil { ($0.typeSize, $0.ordered) = ("\(size)", true) }
            }.group)
        }
    }
}
