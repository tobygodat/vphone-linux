import FoundationEssentials

public struct Font: Hashable, Sendable {
    public enum Weight: Int, Sendable {
        case ultraLight = 100, thin = 200, light = 300, regular = 400, medium = 500
        case semibold = 600, bold = 700, heavy = 800, black = 900
    }
    public enum Design: String, Sendable { case `default`, serif, rounded, monospaced }
    public enum TextStyle: String, CaseIterable, Sendable {
        case largeTitle, title, title2, title3, headline, subheadline, body, callout, footnote, caption, caption2

        /// iOS sizes at the default Dynamic Type setting.
        var size: Double {
            switch self {
            case .largeTitle: 34
            case .title: 28
            case .title2: 22
            case .title3: 20
            case .headline, .body: 17
            case .callout: 16
            case .subheadline: 15
            case .footnote: 13
            case .caption: 12
            case .caption2: 11
            }
        }
    }

    public static let largeTitle = Font(.largeTitle)
    public static let title = Font(.title)
    public static let title2 = Font(.title2)
    public static let title3 = Font(.title3)
    public static let headline = Font(.headline)
    public static let subheadline = Font(.subheadline)
    public static let body = Font(.body)
    public static let callout = Font(.callout)
    public static let footnote = Font(.footnote)
    public static let caption = Font(.caption)
    public static let caption2 = Font(.caption2)

    private let style: TextStyle
    private var size: Double?
    private var weight: Weight?
    private(set) var design: Design
    private(set) var isItalic = false
    private(set) var hasEqualDigits = false
    /// The name of a font that the app ships. The drawing looks for its file, and uses the system font if there is none.
    private(set) var name: String?
    /// The text style that such a font grows with. Nil if it keeps its size.
    private(set) var scaling: TextStyle?

    private init(_ style: TextStyle, size: Double? = nil, weight: Weight? = nil, design: Design = .default) {
        self.style = style
        self.size = size
        self.weight = weight
        self.design = design
    }

    var rawValue: String { style.rawValue }

    /// Set once an app asks for more than a text style. A style alone keeps each layout's own size for it.
    /// Stops the app if its text can't have this size.
    @discardableResult @MainActor func checkSize() -> Bool {
        guard let size = exact?.size, !(1...1024).contains(size) else { return true }
        Host.unsupported = "Use a system font size from 1 to 1024."
        return false
    }

    var exact: (size: Double, weight: Weight)? {
        guard size != nil || weight != nil else { return nil }
        return (size ?? style.size, weight ?? (size == nil && style == .headline ? .semibold : .regular))
    }

    public static func system(size: CGFloat, weight: Weight? = nil, design: Design? = nil) -> Font {
        // Never the style of exactly this size, whose lines are further apart than those of a font given by size.
        let near: TextStyle = switch size {
        case 12: .caption2
        case ..<13: .caption
        case ..<15: .subheadline
        case ..<17: .body
        case ..<20: .title3
        case ..<25: size == 22 ? .title3 : .title2
        case ..<30: size == 28 ? .title2 : .title
        default: size == 34 ? .title : .largeTitle
        }
        return Font(near, size: size, weight: weight, design: design ?? .default)
    }

    public static func system(_ style: TextStyle, design: Design? = nil, weight: Weight? = nil) -> Font {
        Font(style, weight: weight, design: design ?? .default)
    }

    public static func custom(_ name: String, size: CGFloat) -> Font { custom(name, size: size, relativeTo: .body) }
    public static func custom(_ name: String, size: CGFloat, relativeTo style: TextStyle) -> Font {
        system(size: size).with { ($0.name, $0.scaling) = (name, style) }
    }
    public static func custom(_ name: String, fixedSize: CGFloat) -> Font { system(size: fixedSize).with { $0.name = name } }

    public func weight(_ weight: Weight) -> Font { with { $0.weight = weight } }
    public func bold() -> Font { weight(.bold) }
    public func italic() -> Font { with { $0.isItalic = true } }
    public func monospacedDigit() -> Font { with { $0.hasEqualDigits = true } }
    public func monospaced() -> Font { with { $0.design = .monospaced } }

    private func with(_ change: (inout Font) -> Void) -> Font {
        var font = self
        change(&font)
        return font
    }
}

extension Font.Weight? {
    var isBold: Bool { map { $0.rawValue >= Font.Weight.semibold.rawValue } ?? false }
    /// The drawing of older screens knows only bold and the weight of the font.
    var needsOrder: Bool { self != .bold }
}
