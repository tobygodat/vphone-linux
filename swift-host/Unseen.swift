// Modifiers for what a check never does or sees: what a keyboard offers, help for a pointer, touch feedback, and the system's own bars.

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

public enum ColorRenderingMode: Sendable { case nonLinear, linear, extendedLinear }

extension View {
    /// Only tells the keyboard what to offer.
    public func textContentType(_ type: UITextContentType?) -> some View { self }
    public func help(_ text: Text) -> some View { self }
    @_disfavoredOverload public func help(_ text: some StringProtocol) -> some View { self }
    public func statusBarHidden(_ hidden: Bool = true) -> some View { self }
    public func persistentSystemOverlays(_ visibility: Visibility) -> some View { self }

    public func sensoryFeedback<Trigger: Equatable>(_ feedback: SensoryFeedback, trigger: Trigger) -> some View { self }
    public func sensoryFeedback<Trigger: Equatable>(
        _ feedback: SensoryFeedback, trigger: Trigger, condition: @escaping (Trigger, Trigger) -> Bool
    ) -> some View { self }
    public func sensoryFeedback<Trigger: Equatable>(trigger: Trigger, _ feedback: @escaping (Trigger, Trigger) -> SensoryFeedback?) -> some View { self }

    /// The view already looks here as it would in one layer.
    public func drawingGroup(opaque: Bool = false, colorMode: ColorRenderingMode = .nonLinear) -> some View { self }
}
