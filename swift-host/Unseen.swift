// Modifiers for what a check never does or never sees on the screen: what a keyboard offers, what a pointer or a scrolling finger does, the system's own bars, and touch feedback.

/// The named kinds play on an iPhone. The others play only on a watch or a Mac.
public struct SensoryFeedback: Equatable, Sendable {
    public enum Weight: Sendable { case light, medium, heavy }
    public enum Flexibility: Sendable { case rigid, solid, soft }
    /// As a check sees it.
    let haptic: String?

    public static let success = Self(haptic: "notification success"), warning = Self(haptic: "notification warning")
    public static let error = Self(haptic: "notification error"), selection = Self(haptic: "selection"), impact = Self(haptic: "impact medium")
    public static let increase = Self(haptic: nil), decrease = Self(haptic: nil), start = Self(haptic: nil), stop = Self(haptic: nil)
    public static let alignment = Self(haptic: nil), levelChange = Self(haptic: nil)
    public static func impact(weight: Weight = .medium, intensity: Double = 1) -> Self { Self(haptic: "impact \(weight)") }
    public static func impact(flexibility: Flexibility, intensity: Double = 1) -> Self {
        Self(haptic: "impact \(flexibility == .solid ? "medium" : "\(flexibility)")")
    }
}

public struct UITextContentType: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    private init(_ name: String) { rawValue = name }

    public static let name = Self("name"), namePrefix = Self("name-prefix"), givenName = Self("given-name"), middleName = Self("middle-name")
    public static let familyName = Self("family-name"), nameSuffix = Self("name-suffix"), nickname = Self("nickname"), jobTitle = Self("organization-title")
    public static let organizationName = Self("organization"), location = Self("location"), fullStreetAddress = Self("street-address")
    public static let streetAddressLine1 = Self("address-line1"), streetAddressLine2 = Self("address-line2"), addressCity = Self("address-level2")
    public static let addressState = Self("address-level1"), addressCityAndState = Self("address-level1+2"), sublocality = Self("address-level3")
    public static let countryName = Self("country-name"), postalCode = Self("postal-code"), telephoneNumber = Self("tel"), emailAddress = Self("email")
    public static let URL = Self("url"), creditCardNumber = Self("cc-number"), username = Self("username"), password = Self("password")
    public static let newPassword = Self("new-password"), oneTimeCode = Self("one-time-code"), dateTime = Self("date-time"), birthdate = Self("bday")
}

public struct ScrollIndicatorVisibility: Equatable, Sendable {
    private let name: String
    public static let automatic = Self(name: "automatic"), visible = Self(name: "visible"), hidden = Self(name: "hidden"), never = Self(name: "never")
}
public struct ScrollBounceBehavior: Equatable, Sendable {
    private let name: String
    public static let automatic = Self(name: "automatic"), always = Self(name: "always"), basedOnSize = Self(name: "basedOnSize")
}

public struct ToolbarTitleDisplayMode: Sendable {
    let mode: NavigationBarItem.TitleDisplayMode
    public static let automatic = Self(mode: .automatic), inline = Self(mode: .inline), large = Self(mode: .large)
}
public enum AccessibilityAdjustmentDirection: Hashable, Sendable { case increment, decrement }

@preconcurrency @MainActor public protocol FormStyle {}
public struct AutomaticFormStyle: FormStyle { public init() {} }
public struct GroupedFormStyle: FormStyle { public init() {} }
extension FormStyle where Self == AutomaticFormStyle { public static var automatic: Self { Self() } }
extension FormStyle where Self == GroupedFormStyle { public static var grouped: Self { Self() } }

public struct ScrollEdgeEffectStyle: Hashable, Sendable {
    private let name: String
    public static let automatic = Self(name: "automatic"), hard = Self(name: "hard"), soft = Self(name: "soft")
}

/// What the shape of a view's content counts for.
public struct ContentShapeKinds: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let interaction = Self(rawValue: 1), dragPreview = Self(rawValue: 2), contextMenuPreview = Self(rawValue: 4)
    public static let hoverEffect = Self(rawValue: 8), focusEffect = Self(rawValue: 16), accessibility = Self(rawValue: 32)
}

public struct MenuOrder: Equatable, Hashable, Sendable {
    private let name: String
    public static let automatic = Self(name: "automatic"), priority = Self(name: "priority"), fixed = Self(name: "fixed")
}

/// How large a sheet is where there is room around it. On an iPhone, a sheet is as wide as the screen.
public protocol PresentationSizing {}
public struct AutomaticPresentationSizing: PresentationSizing, Sendable { public init() {} }
public struct PagePresentationSizing: PresentationSizing, Sendable { public init() {} }
public struct FormPresentationSizing: PresentationSizing, Sendable { public init() {} }
public struct FittedPresentationSizing: PresentationSizing, Sendable { public init() {} }
extension PresentationSizing where Self == AutomaticPresentationSizing { public static var automatic: Self { Self() } }
extension PresentationSizing where Self == PagePresentationSizing { public static var page: Self { Self() } }
extension PresentationSizing where Self == FormPresentationSizing { public static var form: Self { Self() } }
extension PresentationSizing where Self == FittedPresentationSizing { public static var fitted: Self { Self() } }
extension PresentationSizing {
    public func fitted(horizontal: Bool, vertical: Bool) -> some PresentationSizing { self }
    public func sticky(horizontal: Bool = false, vertical: Bool = false) -> some PresentationSizing { self }
}

public struct TabBarMinimizeBehavior: Hashable, Sendable {
    private let name: String
    public static let automatic = Self(name: "automatic"), onScrollDown = Self(name: "onScrollDown")
    public static let onScrollUp = Self(name: "onScrollUp"), never = Self(name: "never")
}
public struct PresentationContentInteraction: Equatable, Sendable {
    private let name: String
    public static let automatic = Self(name: "automatic"), resizes = Self(name: "resizes"), scrolls = Self(name: "scrolls")
}

public enum ColorRenderingMode: Sendable { case nonLinear, linear, extendedLinear }

extension View {
    /// Only tells the keyboard what to offer.
    public func textContentType(_ type: UITextContentType?) -> some View { self }
    public func help(_ text: Text) -> some View { self }
    @_disfavoredOverload public func help(_ text: some StringProtocol) -> some View { self }
    /// Only matters to a finger, a pointer, or the picture of a view in a long press or drag.
    public func contentShape(_ kind: ContentShapeKinds, _ shape: some Shape, eoFill: Bool = false) -> some View { self }
    /// The tab bar keeps its size when a page scrolls.
    public func tabBarMinimizeBehavior(_ behavior: TabBarMinimizeBehavior) -> some View { self }
    /// Whether a finger on a sheet's content first scrolls it or makes the sheet larger.
    public func presentationContentInteraction(_ behavior: PresentationContentInteraction) -> some View { self }
    public func presentationSizing(_ sizing: some PresentationSizing) -> some View { self }
    /// A menu lists its items in the order of the code.
    public func menuOrder(_ order: MenuOrder) -> some View { self }
    /// Only hidden on the lock screen and in widgets.
    public func privacySensitive(_ sensitive: Bool = true) -> some View { self }
    public func persistentSystemOverlays(_ visibility: Visibility) -> some View { self }

    /// Every row is on the screen, so nothing scrolls. On an iPhone, indicators show only while it does.
    public func scrollIndicators(_ visibility: ScrollIndicatorVisibility, axes: Axis.Set = [.vertical, .horizontal]) -> some View { self }
    public func scrollBounceBehavior(_ behavior: ScrollBounceBehavior, axes: Axis.Set = [.vertical]) -> some View { self }
    public func scrollDisabled(_ disabled: Bool) -> some View { environment(\.isScrollEnabled, !disabled) }
    /// Content is always cut off at the edge of its scroll view.
    public func scrollClipDisabled(_ disabled: Bool = true) -> some View { self }
    /// The host lays everything out from left to right.
    public func flipsForRightToLeftLayoutDirection(_ enabled: Bool) -> some View { self }
    /// How content fades out under a bar.
    public func scrollEdgeEffectStyle(_ style: ScrollEdgeEffectStyle?, for edges: Edge.Set) -> some View { self }
    public func scrollEdgeEffectHidden(_ hidden: Bool = true, for edges: Edge.Set = .all) -> some View { self }
    /// On an iPhone, a form is grouped anyway.
    public func formStyle(_ style: some FormStyle) -> some View { self }
    public func toolbarTitleDisplayMode(_ mode: ToolbarTitleDisplayMode) -> some View { navigationBarTitleDisplayMode(mode.mode) }
    /// Only an accessibility service adjusts a view.
    public func accessibilityAdjustableAction(_ handler: @escaping (AccessibilityAdjustmentDirection) -> Void) -> some View { self }
    /// An iPhone has no pointer.
    public func onHover(perform action: @escaping (_ isHovering: Bool) -> Void) -> some View { self }

    /// Checked with `["did", "haptic", "notification success"]`.
    public func sensoryFeedback<Trigger: Equatable>(_ feedback: SensoryFeedback, trigger: Trigger) -> some View {
        sensoryFeedback(trigger: trigger) { _, _ in feedback }
    }
    public func sensoryFeedback<Trigger: Equatable>(
        _ feedback: SensoryFeedback, trigger: Trigger, condition: @escaping (_ oldValue: Trigger, _ newValue: Trigger) -> Bool
    ) -> some View {
        sensoryFeedback(trigger: trigger) { condition($0, $1) ? feedback : nil }
    }
    public func sensoryFeedback<Trigger: Equatable>(
        trigger: Trigger, _ feedback: @escaping (_ oldValue: Trigger, _ newValue: Trigger) -> SensoryFeedback?
    ) -> some View {
        onChange(of: trigger) { old, new in
            if let haptic = feedback(old, new)?.haptic { SideEffects.record("haptic", haptic) }
        }
    }

    /// The view already looks here as it would in one layer.
    public func drawingGroup(opaque: Bool = false, colorMode: ColorRenderingMode = .nonLinear) -> some View { self }
}
