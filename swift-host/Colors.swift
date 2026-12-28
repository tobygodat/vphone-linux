import FoundationEssentials
import func Glibc.pow

public struct Color: Hashable, Sendable {
    let rawValue: String
    @_spi(Resources) public init(hex: String) { rawValue = hex }
    @_spi(Resources) public var hex: String { rawValue }

    public static let primary = Color(hex: "primary")
    public static let secondary = Color(hex: "secondary")
    public static let accentColor = Color(hex: "accentColor")
    public static let clear = Color(hex: "clear")
    public static let white = Color(hex: "white")
    public static let gray = Color(hex: "gray")
    public static let black = Color(hex: "black")
    public static let red = Color(hex: "red")
    public static let orange = Color(hex: "orange")
    public static let yellow = Color(hex: "yellow")
    public static let green = Color(hex: "green")
    public static let mint = Color(hex: "mint")
    public static let teal = Color(hex: "teal")
    public static let cyan = Color(hex: "cyan")
    public static let blue = Color(hex: "blue")
    public static let indigo = Color(hex: "indigo")
    public static let purple = Color(hex: "purple")
    public static let pink = Color(hex: "pink")
    public static let brown = Color(hex: "brown")

    public func cornerRadius(_ radius: Double) -> RoundedColor {
        RoundedColor(color: self, radius: min(radius, 10_000))
    }
}

extension Color: Encodable {
    public func encode(to encoder: any Encoder) throws {
        var value = encoder.singleValueContainer()
        try value.encode(rawValue)
    }
}

extension Color {
    public enum RGBColorSpace: Hashable, Sendable { case sRGB, sRGBLinear, displayP3 }

    public init(_ colorSpace: RGBColorSpace = .sRGB, red: Double, green: Double, blue: Double, opacity: Double = 1) {
        var rgb = [red, green, blue]
        if colorSpace == .displayP3 {
            let (r, g, b) = (Self.linear(red), Self.linear(green), Self.linear(blue))
            rgb = [
                1.22494018 * r - 0.22494018 * g,
                -0.04205695 * r + 1.04205695 * g,
                -0.01963755 * r - 0.07863605 * g + 1.0982736 * b,
            ]
        }
        if colorSpace != .sRGB {
            rgb = rgb.map { $0 <= 0.0031308 ? 12.92 * $0 : 1.055 * pow($0, 1 / 2.4) - 0.055 }
        }
        self.init(hex: "#" + rgb.map(Self.byte).joined() + (Self.byte(opacity) == "ff" ? "" : Self.byte(opacity)))
    }

    @_disfavoredOverload @_alwaysEmitIntoClient public init(_ color: Color) { self = color }

    public init(_ colorSpace: RGBColorSpace = .sRGB, white: Double, opacity: Double = 1) {
        self.init(colorSpace, red: white, green: white, blue: white, opacity: opacity)
    }

    public init(hue: Double, saturation: Double, brightness: Double, opacity: Double = 1) {
        func channel(_ offset: Double) -> Double {
            let k = (offset + min(max(hue, 0), 1) * 6).truncatingRemainder(dividingBy: 6)
            return brightness * (1 - saturation * max(0, min(k, 4 - k, 1)))
        }
        self.init(red: channel(5), green: channel(3), blue: channel(1), opacity: opacity)
    }

    /// Keeps a named color's name, so that each layout can use its own shade: "red" becomes "red@80".
    public func opacity(_ opacity: Double) -> Color {
        if let (light, dark) = shades { return Color(light: light.opacity(opacity), dark: dark.opacity(opacity)) }
        let isHex = rawValue.hasPrefix("#")
        let base = isHex ? String(rawValue.prefix(7)) : String(rawValue.prefix { $0 != "@" })
        let suffix = rawValue.dropFirst(isHex ? 7 : base.count + 1)
        let old = suffix.isEmpty ? 1 : Double(Int(suffix, radix: 16) ?? 255) / 255
        let alpha = Self.byte(old * min(max(opacity, 0), 1))
        return Color(hex: alpha == "ff" ? base : isHex ? base + alpha : base + "@" + alpha)
    }

    /// A color with two shades is written as "light|dark".
    @_spi(Resources) public init(light: Color, dark: Color) {
        self.init(hex: light == dark ? light.rawValue : light.rawValue + "|" + dark.rawValue)
    }

    @_spi(Resources) public var shades: (light: Color, dark: Color)? {
        guard let bar = rawValue.firstIndex(of: "|") else { return nil }
        return (Color(hex: String(rawValue[..<bar])), Color(hex: String(rawValue[rawValue.index(after: bar)...])))
    }

    private static func linear(_ value: Double) -> Double {
        value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }

    private static func byte(_ value: Double) -> String {
        let text = String(Int((min(max(value.isNaN ? 0 : value, 0), 1) * 255).rounded()), radix: 16)
        return text.count == 1 ? "0" + text : text
    }
}
