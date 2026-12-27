@_spi(Resources) import SwiftUI
@_spi(Resources) import VPhoneAssets

/// The system font. The host can't load other fonts, so asking for one stops the app with a message.
open class UIFont: NSObject, @unchecked Sendable {
    public struct Weight: RawRepresentable, Hashable, Sendable {
        public let rawValue: CGFloat
        public init(rawValue: CGFloat) { self.rawValue = rawValue }
        public init(_ rawValue: CGFloat) { self.rawValue = rawValue }
        /// Apple keeps its own weights as 32-bit numbers.
        private init(_ value: Float) { rawValue = CGFloat(value) }
        public static let ultraLight = Weight(Float(-0.8)), thin = Weight(Float(-0.6)), light = Weight(Float(-0.4)), regular = Weight(Float(0))
        public static let medium = Weight(Float(0.23)), semibold = Weight(Float(0.3)), bold = Weight(Float(0.4))
        public static let heavy = Weight(Float(0.56)), black = Weight(Float(0.62))

        private static let all: [(Weight, Font.Weight, String)] = [
            (.ultraLight, .ultraLight, "Ultralight"), (.thin, .thin, "Thin"), (.light, .light, "Light"), (.regular, .regular, "Regular"),
            (.medium, .medium, "Medium"), (.semibold, .semibold, "Semibold"), (.bold, .bold, "Bold"), (.heavy, .heavy, "Heavy"), (.black, .black, "Black"),
        ]
        private var nearest: (Weight, Font.Weight, String) {
            Self.all.min { abs($0.0.rawValue - rawValue) < abs($1.0.rawValue - rawValue) }!
        }
        var swiftUI: Font.Weight { nearest.1 }
        var name: String { nearest.2 }
    }

    public struct TextStyle: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let largeTitle = Self(rawValue: "UICTFontTextStyleTitle0"), title1 = Self(rawValue: "UICTFontTextStyleTitle1")
        public static let title2 = Self(rawValue: "UICTFontTextStyleTitle2"), title3 = Self(rawValue: "UICTFontTextStyleTitle3")
        public static let headline = Self(rawValue: "UICTFontTextStyleHeadline"), subheadline = Self(rawValue: "UICTFontTextStyleSubhead")
        public static let body = Self(rawValue: "UICTFontTextStyleBody"), callout = Self(rawValue: "UICTFontTextStyleCallout")
        public static let footnote = Self(rawValue: "UICTFontTextStyleFootnote")
        public static let caption1 = Self(rawValue: "UICTFontTextStyleCaption1"), caption2 = Self(rawValue: "UICTFontTextStyleCaption2")

        var swiftUI: (style: Font.TextStyle, size: CGFloat) {
            switch self {
            case .largeTitle: (.largeTitle, 34)
            case .title1: (.title, 28)
            case .title2: (.title2, 22)
            case .title3: (.title3, 20)
            case .headline: (.headline, 17)
            case .subheadline: (.subheadline, 15)
            case .callout: (.callout, 16)
            case .footnote: (.footnote, 13)
            case .caption1: (.caption, 12)
            case .caption2: (.caption2, 11)
            default: (.body, 17)
            }
        }
    }

    /// Everything that tells one system font from another.
    struct Look: Hashable {
        var size: CGFloat
        var weight = Weight.regular
        var design = Font.Design.default
        var isItalic = false
        var style: TextStyle?
    }

    let look: Look
    init(_ look: Look) { self.look = look }

    public static func systemFont(ofSize size: CGFloat, weight: Weight = .regular) -> UIFont { UIFont(Look(size: size, weight: weight)) }
    public static func boldSystemFont(ofSize size: CGFloat) -> UIFont { systemFont(ofSize: size, weight: .semibold) }
    public static func italicSystemFont(ofSize size: CGFloat) -> UIFont { UIFont(Look(size: size, isItalic: true)) }
    public static func monospacedSystemFont(ofSize size: CGFloat, weight: Weight) -> UIFont {
        UIFont(Look(size: size, weight: weight, design: .monospaced))
    }
    public static func monospacedDigitSystemFont(ofSize size: CGFloat, weight: Weight) -> UIFont { systemFont(ofSize: size, weight: weight) }
    public static func preferredFont(forTextStyle style: TextStyle) -> UIFont { UIFontDescriptor.preferredFontDescriptor(withTextStyle: style).font }

    public convenience init(descriptor: UIFontDescriptor, size: CGFloat) {
        var look = descriptor.look
        if size > 0 { look.size = size }
        self.init(look)
    }

    /// Nil for a font that neither iOS nor the app has, as on Apple.
    public convenience init?(name: String, size: CGFloat) {
        guard Self.exists(name) else { return nil }
        reportResource("UIFont(name: \(name.debugDescription)): the host can only use the system font.")
        self.init(Look(size: size))
    }

    /// The first words of the font families that come with iOS.
    private static let families = """
        Academy AlNile American Apple Arial Avenir Baskerville Bodoni Bradley Chalkboard Chalkduster Charter Cochin Copperplate \
        Courier Damascus Devanagari Didot DIN Euphemia Farah Futura Galvji GeezaPro Georgia Gill Grantha Gujarati Gurmukhi Heiti \
        Helvetica Hiragino Hoefler Impact Kailasa Kefa Khmer Kohinoor Lao Malayalam Marker Menlo Mishafi Mukta Myanmar Noteworthy \
        Noto Optima Palatino Papyrus Party PingFang Rockwell Savoye Sinhala Snell STIX Symbol Tamil Thonburi Times Trebuchet Verdana \
        Zapf Zapfino
        """.split(separator: " ")

    private static func exists(_ name: String) -> Bool {
        if families.contains(where: { name.hasPrefix($0) }) { return true }
        let files = ["ttf", "otf", "ttc"].flatMap { Bundle.main.paths(forResourcesOfType: $0, inDirectory: nil) }
        func plain(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
        return files.contains { file in
            let (file, name) = (plain(String(file.split(separator: "/").last!.prefix { $0 != "." })), plain(name))
            return file.hasPrefix(name.prefix(4)) || name.hasPrefix(file.prefix(4))
        }
    }

    public static let systemFontSize: CGFloat = 14
    public static let smallSystemFontSize: CGFloat = 12
    public static let labelFontSize: CGFloat = 17
    public static let buttonFontSize: CGFloat = 18

    open var pointSize: CGFloat { look.size }
    /// These follow from the size alone, in every weight and in the monospaced design.
    open var lineHeight: CGFloat { look.size * 2444 / 2048 }
    open var ascender: CGFloat { look.size * 1950 / 2048 }
    open var descender: CGFloat { look.size * -494 / 2048 }

    open var fontName: String {
        guard look.design == .default || look.design == .monospaced else {
            reportResource("UIFont.fontName: the host does not know Apple's name for the \(look.design.rawValue) design.")
            return ""
        }
        return (look.design == .monospaced ? ".AppleSystemUIFontMonospaced-" : ".SFUI-") + look.weight.name + (look.isItalic ? "Italic" : "")
    }
    open var familyName: String {
        guard look.design == .default || look.design == .monospaced else {
            reportResource("UIFont.familyName: the host does not know Apple's name for the \(look.design.rawValue) design.")
            return ""
        }
        return look.design == .monospaced ? ".AppleSystemUIFontMonospaced" : ".AppleSystemUIFont"
    }

    open var fontDescriptor: UIFontDescriptor { UIFontDescriptor(look) }
    open func withSize(_ size: CGFloat) -> UIFont {
        var look = look
        (look.size, look.style) = (size, nil)
        return UIFont(look)
    }

    open override func isEqual(_ object: Any?) -> Bool { (object as? UIFont)?.look == look }
    open override var hash: Int { look.hashValue }
}

open class UIFontDescriptor: NSObject, @unchecked Sendable {
    public struct SymbolicTraits: OptionSet, Sendable {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }
        public static let traitItalic = Self(rawValue: 1), traitBold = Self(rawValue: 2), traitMonoSpace = Self(rawValue: 1 << 10)
    }

    public struct SystemDesign: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let `default` = Self(rawValue: "NSCTFontUIFontDesignDefault"), rounded = Self(rawValue: "NSCTFontUIFontDesignRounded")
        public static let serif = Self(rawValue: "NSCTFontUIFontDesignSerif"), monospaced = Self(rawValue: "NSCTFontUIFontDesignMonospaced")
    }

    let look: UIFont.Look
    init(_ look: UIFont.Look) { self.look = look }
    var font: UIFont { UIFont(look) }

    public static func preferredFontDescriptor(withTextStyle style: UIFont.TextStyle) -> UIFontDescriptor {
        UIFontDescriptor(UIFont.Look(size: style.swiftUI.size, weight: style == .headline ? .semibold : .regular, style: style))
    }

    open var pointSize: CGFloat { look.size }
    open var symbolicTraits: SymbolicTraits {
        var traits: SymbolicTraits = look.isItalic ? .traitItalic : []
        if look.weight.rawValue >= UIFont.Weight.semibold.rawValue { traits.insert(.traitBold) }
        if look.design == .monospaced { traits.insert(.traitMonoSpace) }
        return traits
    }

    /// Nil for a trait that the system font does not come in.
    open func withSymbolicTraits(_ traits: SymbolicTraits) -> UIFontDescriptor? {
        guard traits.isSubset(of: [.traitItalic, .traitBold]) else { return nil }
        return changing {
            $0.isItalic = traits.contains(.traitItalic)
            $0.weight = traits.contains(.traitBold) ? (symbolicTraits.contains(.traitBold) ? $0.weight : .bold) : .regular
        }
    }
    open func withDesign(_ design: SystemDesign) -> UIFontDescriptor? {
        changing { $0.design = design == .rounded ? .rounded : design == .serif ? .serif : design == .monospaced ? .monospaced : .default }
    }
    open func withSize(_ size: CGFloat) -> UIFontDescriptor { changing { ($0.size, $0.style) = (size, nil) } }

    private func changing(_ change: (inout UIFont.Look) -> Void) -> UIFontDescriptor {
        var look = look
        change(&look)
        return UIFontDescriptor(look)
    }

    open override func isEqual(_ object: Any?) -> Bool { (object as? UIFontDescriptor)?.look == look }
    open override var hash: Int { look.hashValue }
}

extension Font {
    public init(_ font: UIFont) {
        let look = font.look
        var result: Font = if let style = look.style {
            .system(style.swiftUI.style, design: look.design == .default ? nil : look.design,
                    weight: look.weight == (style == .headline ? .semibold : .regular) ? nil : look.weight.swiftUI)
        } else {
            .system(size: look.size, weight: look.weight.swiftUI, design: look.design)
        }
        if look.isItalic { result = result.italic() }
        self = result
    }
}
