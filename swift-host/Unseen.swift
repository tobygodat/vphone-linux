// Modifiers for what a check never does or sees: keys, pointers, links into the app, touch feedback, and the system's own bars.

public struct KeyEquivalent: Hashable, Sendable, ExpressibleByExtendedGraphemeClusterLiteral {
    public let character: Character
    public init(_ character: Character) { self.character = character }
    public init(extendedGraphemeClusterLiteral character: Character) { self.character = character }

    public static let `return` = Self("\r"), escape = Self("\u{1b}"), space = Self(" "), tab = Self("\t"), delete = Self("\u{8}")
    public static let upArrow = Self("\u{f700}"), downArrow = Self("\u{f701}"), leftArrow = Self("\u{f702}"), rightArrow = Self("\u{f703}")
}

public struct EventModifiers: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let capsLock = Self(rawValue: 1), shift = Self(rawValue: 2), control = Self(rawValue: 4)
    public static let option = Self(rawValue: 8), command = Self(rawValue: 16), numericPad = Self(rawValue: 32), all = Self(rawValue: 63)
}

public struct KeyboardShortcut: Hashable, Sendable {
    public let key: KeyEquivalent
    private let bits: Int
    public var modifiers: EventModifiers { EventModifiers(rawValue: bits) }
    public init(_ key: KeyEquivalent, modifiers: EventModifiers = .command) { (self.key, bits) = (key, modifiers.rawValue) }
    public static let defaultAction = Self(.return, modifiers: []), cancelAction = Self(.escape, modifiers: [])
}

public struct SensoryFeedback: Equatable, Sendable {
    public enum Weight: Sendable { case light, medium, heavy }
    public enum Flexibility: Sendable { case rigid, solid, soft }
    private let name: String

    public static let success = Self(name: "success"), warning = Self(name: "warning"), error = Self(name: "error")
    public static let selection = Self(name: "selection"), increase = Self(name: "increase"), decrease = Self(name: "decrease")
    public static let start = Self(name: "start"), stop = Self(name: "stop"), impact = Self(name: "impact")
    public static let alignment = Self(name: "alignment"), levelChange = Self(name: "levelChange")
    public static func impact(weight: Weight = .medium, intensity: Double = 1) -> Self { impact }
    public static func impact(flexibility: Flexibility, intensity: Double = 1) -> Self { impact }
}

public enum ColorRenderingMode: Sendable { case nonLinear, linear, extendedLinear }

extension View {
    public func keyboardShortcut(_ key: KeyEquivalent, modifiers: EventModifiers = .command) -> some View { self }
    public func keyboardShortcut(_ shortcut: KeyboardShortcut?) -> some View { self }
    public func help(_ text: Text) -> some View { self }
    @_disfavoredOverload public func help(_ text: some StringProtocol) -> some View { self }
    public func onOpenURL(perform action: @escaping (URL) -> Void) -> some View { self }
    public func statusBarHidden(_ hidden: Bool = true) -> some View { self }
    public func statusBar(hidden: Bool) -> some View { self }
    public func persistentSystemOverlays(_ visibility: Visibility) -> some View { self }

    public func sensoryFeedback<Trigger: Equatable>(_ feedback: SensoryFeedback, trigger: Trigger) -> some View { self }
    public func sensoryFeedback<Trigger: Equatable>(
        _ feedback: SensoryFeedback, trigger: Trigger, condition: @escaping (Trigger, Trigger) -> Bool
    ) -> some View { self }
    public func sensoryFeedback<Trigger: Equatable>(trigger: Trigger, _ feedback: @escaping (Trigger, Trigger) -> SensoryFeedback?) -> some View { self }

    /// The view already looks here as it would in one layer.
    public func drawingGroup(opaque: Bool = false, colorMode: ColorRenderingMode = .nonLinear) -> some View { self }
}
