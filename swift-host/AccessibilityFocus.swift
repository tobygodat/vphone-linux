/// Whether VoiceOver or another assistive technology is at a view. None runs here, so nothing ever has this focus.
@preconcurrency @MainActor @propertyWrapper public struct AccessibilityFocusState<Value: Hashable> {
    private let none: Value

    public init() where Value == Bool { none = false }
    public init(for technologies: AccessibilityTechnologies) where Value == Bool { none = false }
    public init<Name: Hashable>() where Value == Name? { none = nil }
    public init<Name: Hashable>(for technologies: AccessibilityTechnologies) where Value == Name? { none = nil }

    public var wrappedValue: Value {
        get { none }
        nonmutating set {}
    }
    public var projectedValue: Binding { Binding(none: none) }

    @preconcurrency @MainActor @propertyWrapper public struct Binding {
        fileprivate let none: Value
        public var wrappedValue: Value {
            get { none }
            nonmutating set {}
        }
        public var projectedValue: Binding { self }
    }
}

public struct AccessibilityTechnologies: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let voiceOver = Self(rawValue: 1), switchControl = Self(rawValue: 2)
}

public enum AccessibilityHeadingLevel: UInt, Sendable { case unspecified, h1, h2, h3, h4, h5, h6 }

public struct AccessibilityTextContentType: Hashable, Sendable {
    private let name: String
    public static let plain = Self(name: "plain"), console = Self(name: "console"), fileSystem = Self(name: "fileSystem")
    public static let messaging = Self(name: "messaging"), narrative = Self(name: "narrative"), sourceCode = Self(name: "sourceCode")
    public static let spreadsheet = Self(name: "spreadsheet"), wordProcessing = Self(name: "wordProcessing")
}

extension View {
    public func accessibilityFocused(_ condition: AccessibilityFocusState<Bool>.Binding) -> some View { self }
    public func accessibilityFocused<Value: Hashable>(_ binding: AccessibilityFocusState<Value>.Binding, equals value: Value) -> some View { self }
    public func accessibilityHeading(_ level: AccessibilityHeadingLevel) -> some View { self }
    public func accessibilityTextContentType(_ type: AccessibilityTextContentType) -> some View { self }
}

/// Only an assistive technology reads these. They return a `Text`, so that more can follow.
extension Text {
    @_disfavoredOverload public func accessibilityLabel(_ label: String) -> Text { styled { $0.label = $0.label ?? label } }
    public func accessibilityLabel(_ label: Text) -> Text { styled { $0.label = $0.label ?? label.title } }
    public func accessibilityHeading(_ level: AccessibilityHeadingLevel) -> Text { self }
    public func accessibilityTextContentType(_ type: AccessibilityTextContentType) -> Text { self }
    public func speechAdjustedPitch(_ value: Double) -> Text { self }
    public func speechAlwaysIncludesPunctuation(_ value: Bool = true) -> Text { self }
    public func speechAnnouncementsQueued(_ value: Bool = true) -> Text { self }
    public func speechSpellsOutCharacters(_ value: Bool = true) -> Text { self }
}
