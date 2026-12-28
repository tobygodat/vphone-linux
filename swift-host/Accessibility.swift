// Checks see every view that is on the screen, so most of what only an accessibility service reads changes nothing here.

public struct AccessibilityTraits: SetAlgebra, Sendable {
    private var bits: Set<String>
    public init() { bits = [] }
    private init(_ name: String) { bits = [name] }

    public static let isButton = Self("isButton"), isHeader = Self("isHeader"), isSelected = Self("isSelected"), isLink = Self("isLink")
    public static let isSearchField = Self("isSearchField"), isImage = Self("isImage"), playsSound = Self("playsSound")
    public static let isKeyboardKey = Self("isKeyboardKey"), isStaticText = Self("isStaticText"), isSummaryElement = Self("isSummaryElement")
    public static let updatesFrequently = Self("updatesFrequently"), startsMediaSession = Self("startsMediaSession")
    public static let allowsDirectInteraction = Self("allowsDirectInteraction"), causesPageTurn = Self("causesPageTurn")
    public static let isModal = Self("isModal"), isToggle = Self("isToggle"), isTabBar = Self("isTabBar")

    public func contains(_ member: Self) -> Bool { member.bits.isSubset(of: bits) }
    public func union(_ other: Self) -> Self { with(bits.union(other.bits)) }
    public func intersection(_ other: Self) -> Self { with(bits.intersection(other.bits)) }
    public func symmetricDifference(_ other: Self) -> Self { with(bits.symmetricDifference(other.bits)) }
    public mutating func formUnion(_ other: Self) { self = union(other) }
    public mutating func formIntersection(_ other: Self) { self = intersection(other) }
    public mutating func formSymmetricDifference(_ other: Self) { self = symmetricDifference(other) }
    @discardableResult public mutating func insert(_ new: Self) -> (inserted: Bool, memberAfterInsert: Self) {
        defer { formUnion(new) }
        return (!contains(new), new)
    }
    @discardableResult public mutating func remove(_ member: Self) -> Self? {
        let found = intersection(member)
        bits.subtract(member.bits)
        return found.bits.isEmpty ? nil : found
    }
    @discardableResult public mutating func update(with new: Self) -> Self? {
        defer { formUnion(new) }
        return contains(new) ? new : nil
    }
    private func with(_ bits: Set<String>) -> Self {
        var new = Self()
        new.bits = bits
        return new
    }
}

public struct AccessibilityActionKind: Equatable, Sendable {
    private let name: String
    public init(named name: Text) { self.name = name.title }
    private init(_ name: String) { self.name = name }
    public static let `default` = Self("default"), escape = Self("escape"), magicTap = Self("magicTap")
}

extension View {
    /// Checked with `["value", "name", "text"]`. A field, a switch and a picker keep the value they have.
    public func accessibilityValue(_ value: Text) -> some View {
        modify { if !["field", "toggle"].contains($0.kind), $0.picker == nil { $0.hold(value.title) } }
    }
    @_disfavoredOverload public func accessibilityValue(_ value: some StringProtocol) -> some View { accessibilityValue(Text(verbatim: String(value))) }

    /// The view is drawn and found in checks as before. Only the comparison with Apple's recordings leaves it out.
    public func accessibilityHidden(_ hidden: Bool) -> some View { modify { $0.isUnspoken = hidden || $0.isUnspoken } }
    public func accessibilityAddTraits(_ traits: AccessibilityTraits) -> some View {
        #if VPHONE_TESTS
        return modify { if traits.contains(.isButton) { $0.text.set("trait", "\"button\"") } }
        #else
        return self
        #endif
    }
    public func accessibilityRemoveTraits(_ traits: AccessibilityTraits) -> some View { self }
    public func accessibilityAction(_ kind: AccessibilityActionKind = .default, _ handler: @escaping () -> Void) -> some View { self }
    public func accessibilityAction(named name: Text, _ handler: @escaping () -> Void) -> some View { self }
    @_disfavoredOverload public func accessibilityAction(named name: some StringProtocol, _ handler: @escaping () -> Void) -> some View { self }

    // The names before iOS 14.
    public func accessibility(hidden: Bool) -> some View { accessibilityHidden(hidden) }
    public func accessibility(addTraits traits: AccessibilityTraits) -> some View { accessibilityAddTraits(traits) }
    public func accessibility(removeTraits traits: AccessibilityTraits) -> some View { self }
    public func accessibility(hint: Text) -> some View { self }
    public func accessibility(label: Text) -> some View { accessibilityLabel(label) }
    public func accessibility(value: Text) -> some View { accessibilityValue(value) }
    public func accessibility(identifier: String) -> some View { accessibilityIdentifier(identifier) }
}
