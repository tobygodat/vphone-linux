@_exported import CoreGraphics
@_exported import Foundation
@_exported import class SwiftUI.NSUserActivity
@_exported import let SwiftUI.NSUserActivityTypeBrowsingWeb
@_exported import enum SwiftUI.UIKeyboardType
@_exported import enum SwiftUI.UITextAutocapitalizationType
@_spi(Resources) import SwiftUI
@_spi(Resources) import VPhoneAssets

/// What `#colorLiteral` makes where nothing asks for another type.
public typealias _ColorLiteralType = UIColor

/// A color with a light and a dark value.
open class UIColor: NSObject, _ExpressibleByColorLiteral, @unchecked Sendable {
    enum Value: Equatable {
        case rgb(red: Double, green: Double, blue: Double, alpha: Double)
        case white(Double, alpha: Double)

        init(_ hex: UInt32, _ alpha: Double) {
            func channel(_ shift: UInt32) -> Double { Double(hex >> shift & 0xff) / 255 }
            self = .rgb(red: channel(16), green: channel(8), blue: channel(0), alpha: alpha)
        }

        var alpha: Double {
            get {
                switch self {
                case .rgb(_, _, _, let alpha), .white(_, let alpha): alpha
                }
            }
            set {
                switch self {
                case .rgb(let red, let green, let blue, _): self = .rgb(red: red, green: green, blue: blue, alpha: newValue)
                case .white(let white, _): self = .white(white, alpha: newValue)
                }
            }
        }

        var channels: (red: Double, green: Double, blue: Double) {
            switch self {
            case .rgb(let red, let green, let blue, _): (red, green, blue)
            case .white(let white, _): (white, white, white)
            }
        }
    }

    private enum Source {
        case fixed(Value)
        /// `drawn` is what the host calls this color, so that each layout can use its own shade.
        case system(light: Value, dark: Value, drawn: String?)
        case dynamic((UITraitCollection) -> UIColor)
    }

    private let source: Source

    private init(_ source: Source) { self.source = source }
    init(_ value: Value) { source = .fixed(value) }

    static func system(_ light: UInt32, _ dark: UInt32, _ alpha: Double = 1, _ darkAlpha: Double? = nil, as drawn: String? = nil) -> UIColor {
        UIColor(.system(light: Value(light, alpha), dark: Value(dark, darkAlpha ?? alpha), drawn: drawn))
    }

    public init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        source = .fixed(.rgb(red: red, green: green, blue: blue, alpha: min(max(alpha, 0), 1)))
    }

    private static func linear(_ value: Double) -> Double {
        let size = abs(value)
        return (size <= 0.04045 ? size / 12.92 : pow((size + 0.055) / 1.055, 2.4)) * (value < 0 ? -1 : 1)
    }
    private static func encoded(_ value: Double) -> Double {
        let size = abs(value)
        return (size <= 0.0031308 ? size * 12.92 : 1.055 * pow(size, 1 / 2.4) - 0.055) * (value < 0 ? -1 : 1)
    }

    /// Keeps the color in sRGB, as Apple does, where a strong one has channels below 0 or above 1.
    public init(displayP3Red red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        let (r, g, b) = (Self.linear(red), Self.linear(green), Self.linear(blue))
        source = .fixed(.rgb(red: Self.encoded(1.2249402 * r - 0.2249402 * g), green: Self.encoded(-0.0420570 * r + 1.0420570 * g),
                             blue: Self.encoded(-0.0196376 * r - 0.0786361 * g + 1.0982736 * b), alpha: min(max(alpha, 0), 1)))
    }

    public init(white: CGFloat, alpha: CGFloat) { source = .fixed(.white(white, alpha: min(max(alpha, 0), 1))) }

    public init(hue: CGFloat, saturation: CGFloat, brightness: CGFloat, alpha: CGFloat) {
        func channel(_ offset: Double) -> Double {
            let k = (offset + min(max(hue, 0), 1) * 6).truncatingRemainder(dividingBy: 6)
            return brightness * (1 - saturation * max(0, min(k, 4 - k, 1)))
        }
        source = .fixed(.rgb(red: channel(5), green: channel(3), blue: channel(1), alpha: min(max(alpha, 0), 1)))
    }

    public init(cgColor: CGColor) {
        let parts = cgColor.components ?? [0, 0]
        source = .fixed(parts.count == 2 ? .white(parts[0], alpha: parts[1])
            : .rgb(red: parts[0], green: parts[1], blue: parts[2], alpha: parts[3]))
    }

    public init(dynamicProvider: @escaping (UITraitCollection) -> UIColor) { source = .dynamic(dynamicProvider) }

    public required convenience init(_colorLiteralRed red: Float, green: Float, blue: Float, alpha: Float) {
        self.init(red: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: CGFloat(alpha))
    }

    /// A color from the asset catalog, or nil if there is none with this name.
    public init?(named name: String, in bundle: Bundle? = nil, compatibleWith traits: UITraitCollection? = nil) {
        guard let color = Color.inCatalog(name, bundle: bundle) else { return nil }
        source = UIColor(color).source
    }

    public init(resource: ColorResource) { source = UIColor(Color(resource)).source }

    /// The color SwiftUI draws. Its own colors, such as `Color.red`, keep their dark value.
    public init(_ color: Color) {
        if let (light, dark) = color.shades {
            source = .system(light: UIColor(light).current, dark: UIColor(dark).value(dark: true), drawn: color.hex)
            return
        }
        let text = color.hex
        if text.hasPrefix("#"), let number = UInt32(text.dropFirst().prefix(6), radix: 16) {
            source = .fixed(Value(number, Self.opacity(text.dropFirst(7))))
        } else {
            var base = Self.swiftUI(String(text.prefix { $0 != "@" }))
            if case .fixed(let gray) = base.source {
                base = UIColor(red: gray.channels.red, green: gray.channels.green, blue: gray.channels.blue, alpha: gray.alpha)
            }
            let alpha = Self.opacity(text.drop { $0 != "@" }.dropFirst())
            source = alpha == 1 ? base.source : base.withAlphaComponent(alpha * base.value(dark: false).alpha).source
        }
    }

    private static func opacity(_ hex: Substring) -> Double { hex.isEmpty ? 1 : Double(Int(hex, radix: 16) ?? 255) / 255 }

    private static func swiftUI(_ name: String) -> UIColor {
        switch name {
        case "primary": .label
        case "secondary": .secondaryLabel
        case "accentColor": .tintColor
        case "clear": .clear
        case "white": .white
        case "black": .black
        case "red": .systemRed
        case "orange": .systemOrange
        case "yellow": .systemYellow
        case "green": .systemGreen
        case "mint": .systemMint
        case "teal": .systemTeal
        case "cyan": .systemCyan
        case "blue": .systemBlue
        case "indigo": .systemIndigo
        case "purple": .systemPurple
        case "pink": .systemPink
        case "brown": .systemBrown
        case "gray": .systemGray
        default: fatalError("UIKit on this host does not know the color \(name).")
        }
    }

    func value(dark: Bool) -> Value {
        switch source {
        case .fixed(let value): value
        case .system(let light, let darker, _): dark ? darker : light
        case .dynamic(let provider): provider(UITraitCollection(userInterfaceStyle: dark ? .dark : .light)).value(dark: dark)
        }
    }

    private var current: Value { value(dark: Appearance.isDark) }

    /// What the host draws, in its own notation.
    var drawn: Color {
        switch source {
        case .system(_, _, let name?): return Color(hex: name)
        case .dynamic(let provider):
            let light = provider(UITraitCollection(userInterfaceStyle: .light)).drawn
            let dark = provider(UITraitCollection(userInterfaceStyle: .dark)).drawn
            return Color(light: light.shades?.light ?? light, dark: dark.shades?.dark ?? dark)
        case .fixed, .system: return Color(light: Self.color(value(dark: false)), dark: Self.color(value(dark: true)))
        }
    }

    private static func color(_ value: Value) -> Color {
        let (red, green, blue) = value.channels
        return Color(red: red, green: green, blue: blue, opacity: value.alpha)
    }

    open func withAlphaComponent(_ alpha: CGFloat) -> UIColor {
        func faded(_ value: Value) -> Value {
            var value = value
            value.alpha = min(max(alpha, 0), 1)
            return value
        }
        switch source {
        case .fixed(let value): return UIColor(faded(value))
        case .system(let light, let dark, let name):
            let isNamed = name.map { !$0.hasPrefix("#") && light.alpha == 1 && $0 != "clear" } ?? false
            return UIColor(.system(light: faded(light), dark: faded(dark), drawn: isNamed ? Color(hex: name!).opacity(alpha).hex : nil))
        case .dynamic(let provider): return UIColor { provider($0).withAlphaComponent(alpha) }
        }
    }

    open func resolvedColor(with traits: UITraitCollection) -> UIColor {
        switch source {
        case .fixed: self
        case .system: UIColor(value(dark: traits.userInterfaceStyle == .dark))
        case .dynamic(let provider): provider(traits).resolvedColor(with: traits)
        }
    }

    open var cgColor: CGColor {
        switch current {
        case .rgb(let red, let green, let blue, let alpha): CGColor(red: red, green: green, blue: blue, alpha: alpha)
        case .white(let white, let alpha): CGColor(gray: white, alpha: alpha)
        }
    }

    public typealias Channel = UnsafeMutablePointer<CGFloat>

    @discardableResult
    open func getRed(_ red: Channel?, green: Channel?, blue: Channel?, alpha: Channel?) -> Bool {
        let color = current.channels
        red?.pointee = color.red
        green?.pointee = color.green
        blue?.pointee = color.blue
        alpha?.pointee = current.alpha
        return true
    }

    @discardableResult
    open func getHue(_ hue: Channel?, saturation: Channel?, brightness: Channel?, alpha: Channel?) -> Bool {
        let (r, g, b) = current.channels
        let (high, low) = (max(r, g, b), min(r, g, b))
        let range = high - low
        var angle = 0.0
        if range > 0 {
            angle = high == r ? (g - b) / range : high == g ? 2 + (b - r) / range : 4 + (r - g) / range
            if angle < 0 { angle += 6 }
        }
        hue?.pointee = angle / 6
        saturation?.pointee = high > 0 ? range / high : 0
        brightness?.pointee = high
        alpha?.pointee = current.alpha
        return true
    }

    @discardableResult
    open func getWhite(_ white: Channel?, alpha: Channel?) -> Bool {
        let (r, g, b) = current.channels
        // The shares of the three channels are those of an sRGB color profile. They match Apple's grays to 0.00002.
        white?.pointee = r == g && g == b ? r : Self.encoded(0.22249 * Self.linear(r) + 0.71687 * Self.linear(g) + 0.06061 * Self.linear(b))
        alpha?.pointee = current.alpha
        return true
    }

    open override var description: String {
        switch source {
        case .fixed(.rgb(let red, let green, let blue, let alpha)):
            "UIExtendedSRGBColorSpace " + [red, green, blue, alpha].map { String(format: "%g", $0) }.joined(separator: " ")
        case .fixed(.white(let white, let alpha)): "UIExtendedGrayColorSpace " + String(format: "%g %g", white, alpha)
        case .system, .dynamic: super.description
        }
    }

    open override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? UIColor else { return false }
        if self === other { return true }
        switch (source, other.source) {
        case (.fixed(let a), .fixed(let b)): return a == b
        case (.system(let light, let dark, _), .system(let otherLight, let otherDark, _)): return light == otherLight && dark == otherDark
        default: return false
        }
    }

    open override var hash: Int {
        guard case .dynamic = source else { return Int(current.channels.red * 255) << 8 ^ Int(current.channels.blue * 255) }
        return ObjectIdentifier(self).hashValue
    }
}

extension Color {
    public init(uiColor color: UIColor) { self = color.drawn }
    public init(_ color: UIColor) { self = color.drawn }
    public init(cgColor: CGColor) { self = UIColor(cgColor: cgColor).drawn }
    @_disfavoredOverload public init(_ cgColor: CGColor) { self = UIColor(cgColor: cgColor).drawn }

    /// Nil for the colors that differ between light and dark, as on Apple.
    public var cgColor: CGColor? { hex.hasPrefix("#") || hex.hasPrefix("white") || hex.hasPrefix("black") || hex == "clear" ? UIColor(self).cgColor : nil }
}
