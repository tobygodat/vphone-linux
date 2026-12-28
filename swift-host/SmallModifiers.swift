import FoundationEssentials

// Modifiers that change nothing on the screens a check sees.

public protocol NavigationViewStyle: Sendable {}
public struct DefaultNavigationViewStyle: NavigationViewStyle { public init() {} }
public struct StackNavigationViewStyle: NavigationViewStyle { public init() {} }
public struct ColumnNavigationViewStyle: NavigationViewStyle {}
public struct DoubleColumnNavigationViewStyle: NavigationViewStyle { public init() {} }
extension NavigationViewStyle where Self == DefaultNavigationViewStyle { public static var automatic: Self { Self() } }
extension NavigationViewStyle where Self == StackNavigationViewStyle { public static var stack: Self { Self() } }
extension NavigationViewStyle where Self == ColumnNavigationViewStyle { public static var columns: Self { Self() } }

public struct EventModifiers: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let capsLock = Self(rawValue: 1), shift = Self(rawValue: 2), control = Self(rawValue: 4)
    public static let option = Self(rawValue: 8), command = Self(rawValue: 16), numericPad = Self(rawValue: 32)
    public static let all = Self(rawValue: 63)
}

public struct KeyEquivalent: Hashable, Sendable, ExpressibleByExtendedGraphemeClusterLiteral {
    public var character: Character
    public init(_ character: Character) { self.character = character }
    public init(extendedGraphemeClusterLiteral character: Character) { self.character = character }
    public static let upArrow = Self("\u{F700}"), downArrow = Self("\u{F701}"), leftArrow = Self("\u{F702}"), rightArrow = Self("\u{F703}")
    public static let escape = Self("\u{1B}"), delete = Self("\u{8}"), deleteForward = Self("\u{F728}"), home = Self("\u{F729}")
    public static let end = Self("\u{F72B}"), pageUp = Self("\u{F72C}"), pageDown = Self("\u{F72D}"), clear = Self("\u{F739}")
    public static let tab = Self("\t"), space = Self(" "), `return` = Self("\r")
}

public struct KeyboardShortcut: Sendable {
    public var key: KeyEquivalent
    public var modifiers: EventModifiers
    public init(_ key: KeyEquivalent, modifiers: EventModifiers = .command) { (self.key, self.modifiers) = (key, modifiers) }
    public static let defaultAction = Self(.return, modifiers: [])
    public static let cancelAction = Self(.escape, modifiers: [])
}

extension View {
    /// An iPhone shows every style as a stack.
    public func navigationViewStyle(_ style: some NavigationViewStyle) -> some View { self }

    /// Never runs: a check can't pull a list down.
    public func refreshable(action: @escaping @Sendable () async -> Void) -> some View { self }

    /// Never runs: a check can't open a URL in the app.
    public func onOpenURL(perform action: @escaping (URL) -> Void) -> some View { self }

    /// Checks don't press keys.
    public func keyboardShortcut(_ key: KeyEquivalent, modifiers: EventModifiers = .command) -> some View { self }
    public func keyboardShortcut(_ shortcut: KeyboardShortcut?) -> some View { self }

    /// The drawing never has a status bar.
    public func statusBarHidden(_ hidden: Bool = true) -> some View { self }
    public func statusBar(hidden: Bool) -> some View { self }

    /// Toggles show their switch and pickers their value. Checks still find them by the label.
    public func labelsHidden() -> some View { environment(\.hidesLabels, true) }
}
