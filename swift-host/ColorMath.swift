import FoundationEssentials

extension Gradient {
    public struct ColorSpace: Hashable, Sendable {
        private let name: String
        public static let device = Self(name: "device"), perceptual = Self(name: "perceptual")
    }
}

/// Colors as numbers. Only apps that ask for them link this file. Named colors have the values of the recording ColorValues,
/// and other values are rounded to a 255th and stay between 0 and 1, because a `Color` is kept that way here.
extension Color {
    public struct Resolved: Hashable, Sendable, ShapeStyle, CustomStringConvertible {
        public typealias _Resolved = Never
        public var linearRed: Float, linearGreen: Float, linearBlue: Float, opacity: Float

        public init(colorSpace: Color.RGBColorSpace = .sRGB, red: Float, green: Float, blue: Float, opacity: Float = 1) {
            let color = Color(colorSpace, red: Double(red), green: Double(green), blue: Double(blue), opacity: Double(opacity))
            guard colorSpace != .sRGB else {
                (linearRed, linearGreen, linearBlue, self.opacity) = (Self.linear(red), Self.linear(green), Self.linear(blue), opacity)
                return
            }
            self = color.numbers(isDark: false)
        }

        public var red: Float { get { Self.gamma(linearRed) } set { linearRed = Self.linear(newValue) } }
        public var green: Float { get { Self.gamma(linearGreen) } set { linearGreen = Self.linear(newValue) } }
        public var blue: Float { get { Self.gamma(linearBlue) } set { linearBlue = Self.linear(newValue) } }
        public var description: String { Color(self).rawValue.uppercased() }
        public var _paint: _Paint { .color(Color(self)) }

        fileprivate static func linear(_ value: Float) -> Float {
            let size = abs(value), result = size <= 0.04045 ? size / 12.92 : Float(pow(Double((size + 0.055) / 1.055), 2.4))
            return value < 0 ? -result : result
        }
        fileprivate static func gamma(_ value: Float) -> Float {
            let size = abs(value), result = size <= 0.0031308 ? 12.92 * size : Float(1.055 * pow(Double(size), 1 / 2.4) - 0.055)
            return value < 0 ? -result : result
        }
    }

    public init(_ resolved: Resolved) {
        self.init(red: Double(resolved.red), green: Double(resolved.green), blue: Double(resolved.blue), opacity: Double(resolved.opacity))
    }

    public func resolve(in environment: EnvironmentValues) -> Resolved { numbers(isDark: environment.colorScheme == .dark) }

    /// Mixed in Oklab, as the recording MotionValues shows for `.perceptual`, once for each color scheme.
    public func mix(with other: Color, by fraction: Double, in colorSpace: Gradient.ColorSpace = .perceptual) -> Color {
        let share = Float(min(max(fraction, 0), 1))
        func mixed(_ isDark: Bool) -> Color {
            let (a, b) = (numbers(isDark: isDark), other.numbers(isDark: isDark))
            func between(_ a: Float, _ b: Float) -> Float { a + (b - a) * share }
            let opacity = between(a.opacity, b.opacity)
            if colorSpace == .device {
                return Color(Resolved(red: between(a.red, b.red), green: between(a.green, b.green), blue: between(a.blue, b.blue), opacity: opacity))
            }
            let (one, two) = (Self.oklab(a), Self.oklab(b))
            let l = between(one.0, two.0), x = between(one.1, two.1), y = between(one.2, two.2)
            func cube(_ value: Float) -> Float { value * value * value }
            let long = cube(l + 0.3963377774 * x + 0.2158037573 * y), middle = cube(l - 0.1055613458 * x - 0.0638541728 * y)
            let short = cube(l - 0.0894841775 * x - 1.2914855480 * y)
            var result = Resolved(red: 0, green: 0, blue: 0, opacity: opacity)
            result.linearRed = 4.0767416621 * long - 3.3077115913 * middle + 0.2309699292 * short
            result.linearGreen = -1.2684380046 * long + 2.6097574011 * middle - 0.3413193965 * short
            result.linearBlue = -0.0041960863 * long - 0.7034186147 * middle + 1.7076147010 * short
            return Color(result)
        }
        return Color(light: mixed(false), dark: mixed(true))
    }

    private static func oklab(_ color: Resolved) -> (Float, Float, Float) {
        let (r, g, b) = (color.linearRed, color.linearGreen, color.linearBlue)
        let long = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let middle = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let short = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return (0.2104542553 * long + 0.7936177850 * middle - 0.0040720468 * short,
                1.9779984951 * long - 2.4285922050 * middle + 0.4505937099 * short,
                0.0259040371 * long + 0.7827717662 * middle - 0.8086757660 * short)
    }

    private static let named: [String: (light: UInt32, dark: UInt32)] = [
        "primary": (0x000000ff, 0xffffffff), "secondary": (0x3c3c4399, 0xebebf599), "accentColor": (0x0088ffff, 0x0091ffff),
        "clear": (0, 0), "white": (0xffffffff, 0xffffffff), "black": (0x000000ff, 0x000000ff), "background": (0xffffffff, 0x000000ff),
        "gray": (0x8e8e93ff, 0x8e8e93ff), "red": (0xff383cff, 0xff4245ff), "orange": (0xff8d28ff, 0xff9230ff), "yellow": (0xffcc00ff, 0xffd600ff),
        "green": (0x34c759ff, 0x30d158ff), "mint": (0x00c8b3ff, 0x00dac3ff), "teal": (0x00c3d0ff, 0x00d2e0ff), "cyan": (0x00c0e8ff, 0x3cd3feff),
        "blue": (0x0088ffff, 0x0091ffff), "indigo": (0x6155f5ff, 0x6d7cffff), "purple": (0xcb30e0ff, 0xdb34f2ff), "pink": (0xff2d55ff, 0xff375fff),
        "brown": (0xac7f5eff, 0xb78a66ff),
    ]

    fileprivate func numbers(isDark: Bool) -> Resolved {
        let hex = shades.map { isDark ? $0.dark.rawValue : $0.light.rawValue } ?? rawValue
        var bits: UInt32, opacity: Float = 1
        if hex.hasPrefix("#") {
            bits = UInt32(hex.dropFirst(), radix: 16) ?? 0
            if hex.utf8.count == 7 { bits = bits << 8 | 0xff }
        } else {
            let parts = hex.split(separator: "@"), pair = Self.named[String(parts[0])] ?? (0x000000ff, 0xffffffff)
            bits = isDark ? pair.dark : pair.light
            if parts.count == 2 { opacity = Float(UInt32(parts[1], radix: 16) ?? 255) / 255 }
        }
        func channel(_ shift: UInt32) -> Float { Float(bits >> shift & 0xff) / 255 }
        return Resolved(red: channel(24), green: channel(16), blue: channel(8), opacity: channel(0) * opacity)
    }
}
