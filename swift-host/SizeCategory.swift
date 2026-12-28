/// The name that `DynamicTypeSize` had before iOS 15.
public enum ContentSizeCategory: Hashable, CaseIterable, Sendable {
    case extraSmall, small, medium, large, extraLarge, extraExtraLarge, extraExtraExtraLarge
    case accessibilityMedium, accessibilityLarge, accessibilityExtraLarge, accessibilityExtraExtraLarge, accessibilityExtraExtraExtraLarge

    fileprivate var size: DynamicTypeSize { DynamicTypeSize.allCases[Self.allCases.firstIndex(of: self)!] }
    fileprivate init(_ size: DynamicTypeSize) { self = Self.allCases[DynamicTypeSize.allCases.firstIndex(of: size)!] }
    public var isAccessibilityCategory: Bool { size.isAccessibilitySize }

    public static func < (a: Self, b: Self) -> Bool { a.size < b.size }
    public static func <= (a: Self, b: Self) -> Bool { a.size <= b.size }
    public static func > (a: Self, b: Self) -> Bool { a.size > b.size }
    public static func >= (a: Self, b: Self) -> Bool { a.size >= b.size }
}

extension EnvironmentValues {
    public var sizeCategory: ContentSizeCategory {
        get { ContentSizeCategory(dynamicTypeSize) }
        set { dynamicTypeSize = newValue.size }
    }
}

extension View {
    public func environment(_ path: WritableKeyPath<EnvironmentValues, ContentSizeCategory>, _ value: ContentSizeCategory) -> some View {
        dynamicTypeSize(value.size)
    }
}
