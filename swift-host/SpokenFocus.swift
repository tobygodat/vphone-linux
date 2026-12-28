public struct AccessibilityTechnologies: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let voiceOver = Self(rawValue: 1), switchControl = Self(rawValue: 2)
}

/// Which view VoiceOver is on. It never runs here, so no view has its focus, and asking for it changes nothing.
@preconcurrency @MainActor @propertyWrapper public struct AccessibilityFocusState<Value: Hashable> {
    private let none: Value

    public init() where Value == Bool { none = false }
    public init<Name: Hashable>() where Value == Name? { none = nil }
    public init(for technologies: AccessibilityTechnologies) where Value == Bool { none = false }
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

extension View {
    public func accessibilityFocused(_ condition: AccessibilityFocusState<Bool>.Binding) -> some View { self }
    public func accessibilityFocused<Value: Hashable>(_ binding: AccessibilityFocusState<Value>.Binding, equals value: Value) -> some View { self }
}
