/// A message whose values may carry a format and a privacy. The host writes every value, private ones too.
public struct OSLogMessage: ExpressibleByStringInterpolation {
    let text: String
    public init(stringLiteral value: String) { text = value }
    public init(stringInterpolation: OSLogInterpolation) { text = stringInterpolation.text }
}

public struct OSLogInterpolation: StringInterpolationProtocol {
    var text = ""
    public init(literalCapacity: Int, interpolationCount: Int) {}
    public mutating func appendLiteral(_ literal: String) { text += literal }
    public mutating func appendInterpolation(_ value: String, align: OSLogStringAlignment = .none, privacy: OSLogPrivacy = .auto) { text += align.apply(value) }
    @_disfavoredOverload public mutating func appendInterpolation<Value>(_ value: Value, align: OSLogStringAlignment = .none, privacy: OSLogPrivacy = .auto) {
        text += align.apply("\(value)")
    }
    public mutating func appendInterpolation(_ value: Bool, format: OSLogBoolFormat = .truth, privacy: OSLogPrivacy = .auto) {
        text += format == .answer ? (value ? "YES" : "NO") : "\(value)"
    }
    public mutating func appendInterpolation(
        _ value: some FixedWidthInteger, format: OSLogIntegerFormatting = .decimal, align: OSLogStringAlignment = .none, privacy: OSLogPrivacy = .auto
    ) {
        text += align.apply(format.apply(value))
    }
    public mutating func appendInterpolation(
        _ value: Double, format: OSLogFloatFormatting = .fixed, align: OSLogStringAlignment = .none, privacy: OSLogPrivacy = .auto
    ) {
        text += align.apply(printed(format.format, value))
    }
    public mutating func appendInterpolation(
        _ value: Float, format: OSLogFloatFormatting = .fixed, align: OSLogStringAlignment = .none, privacy: OSLogPrivacy = .auto
    ) {
        appendInterpolation(Double(value), format: format, align: align)
    }
}

public struct OSLogPrivacy: Sendable {
    public enum Mask: Sendable { case hash, none }
    public static let `public` = Self(), `private` = Self(), sensitive = Self(), auto = Self()
    public static func `private`(mask: Mask) -> Self { Self() }
    public static func sensitive(mask: Mask) -> Self { Self() }
    public static func auto(mask: Mask) -> Self { Self() }
}

public enum OSLogBoolFormat: Sendable { case truth, answer }

public struct OSLogStringAlignment: Sendable {
    fileprivate let columns: Int
    fileprivate let isRight: Bool
    public static let none = Self(columns: 0, isRight: false)
    public static func right(columns: Int) -> Self { Self(columns: columns, isRight: true) }
    public static func left(columns: Int) -> Self { Self(columns: columns, isRight: false) }
    fileprivate func apply(_ text: String) -> String {
        let gap = String(repeating: " ", count: max(0, columns - text.count))
        return isRight ? gap + text : text + gap
    }
}

public struct OSLogIntegerFormatting: Sendable {
    fileprivate var radix = 10, plus = false, prefix = "", uppercase = false, digits = 0
    public static let decimal = Self(), hex = Self(radix: 16), octal = Self(radix: 8)
    public static func decimal(explicitPositiveSign: Bool = false, minDigits: Int = 0) -> Self { Self(plus: explicitPositiveSign, digits: minDigits) }
    public static func hex(explicitPositiveSign: Bool = false, includePrefix: Bool = false, uppercase: Bool = false, minDigits: Int = 0) -> Self {
        Self(radix: 16, plus: explicitPositiveSign, prefix: includePrefix ? "0x" : "", uppercase: uppercase, digits: minDigits)
    }
    public static func octal(explicitPositiveSign: Bool = false, includePrefix: Bool = false, uppercase: Bool = false, minDigits: Int = 0) -> Self {
        Self(radix: 8, plus: explicitPositiveSign, prefix: includePrefix ? "0o" : "", uppercase: uppercase, digits: minDigits)
    }
    fileprivate func apply(_ value: some FixedWidthInteger) -> String {
        let written = String(value.magnitude, radix: radix, uppercase: uppercase)
        return (value < 0 ? "-" : plus ? "+" : "") + prefix + String(repeating: "0", count: max(0, digits - written.count)) + written
    }
}

public struct OSLogFloatFormatting: Sendable {
    fileprivate let format: String
    private init(_ kind: String, _ precision: Int? = nil, _ plus: Bool = false, _ upper: Bool = false) {
        format = "%" + (plus ? "+" : "") + (precision.map { ".\($0)" } ?? "") + (upper ? kind.uppercased() : kind)
    }
    public static let fixed = Self("f"), hex = Self("a"), exponential = Self("e"), hybrid = Self("g")
    public static func fixed(precision: Int, explicitPositiveSign: Bool = false, uppercase: Bool = false) -> Self { Self("f", precision, explicitPositiveSign, uppercase) }
    public static func fixed(explicitPositiveSign: Bool = false, uppercase: Bool = false) -> Self { Self("f", nil, explicitPositiveSign, uppercase) }
    public static func exponential(precision: Int, explicitPositiveSign: Bool = false, uppercase: Bool = false) -> Self { Self("e", precision, explicitPositiveSign, uppercase) }
    public static func hybrid(precision: Int, explicitPositiveSign: Bool = false, uppercase: Bool = false) -> Self { Self("g", precision, explicitPositiveSign, uppercase) }
}
