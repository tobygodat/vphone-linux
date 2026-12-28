#if VPHONE_VIEW_LOCALE
import FoundationEssentials
#endif

public struct Text: View, Primitive {
    public enum Case: Sendable { case uppercase, lowercase }

    public struct LineStyle: Hashable, Sendable {
        public struct Pattern: Hashable, Sendable {
            let name: String
            public static let solid = Self(name: "solid")
            public static let dot = Self(name: "dot")
            public static let dash = Self(name: "dash")
            public static let dashDot = Self(name: "dashDot")
            public static let dashDotDot = Self(name: "dashDotDot")
        }

        public static let single = Self()
        @_spi(Resources) public let pattern: Pattern
        @_spi(Resources) public let color: Color?
        public init(pattern: Pattern = .solid, color: Color? = nil) { (self.pattern, self.color) = (pattern, color) }
    }

    public enum TruncationMode: String, Sendable { case head, middle, tail }

    let title: String
    var style: TextStyle?
    /// The texts that `+` joined, each with its own style.
    var runs: [Text] = []
    /// What this run shows instead of a title. See TextImages.swift.
    var picture: (() -> Node)?

    @_disfavoredOverload public init(_ title: String) { self.title = title }
    @_disfavoredOverload public init<Title: StringProtocol>(_ title: Title) { self.title = String(title) }
    public init(verbatim title: String) { self.title = title }
    @_spi(Resources) public var plain: String { title }

    #if VPHONE_VIEW_LOCALE
    var localized: ((Locale) -> Text)?

    func resolved(in tree: ViewTree) -> Text {
        guard let locale = tree.environment[.locale, default: nil as Locale?] else { return self }
        return resolved(for: locale)
    }

    func resolved(for locale: Locale) -> Text {
        guard let localized else { return self }
        var text = localized(locale)
        if let style { text = text.styled { $0.fill(from: style) } }
        return text
    }
    #endif

    public var body: Group {
        #if VPHONE_VIEW_LOCALE
        if localized != nil { return Group { [resolved(in: $0).node] } }
        #endif
        return Group([node])
    }

    var node: Node {
        var node = picture?() ?? Node(kind: "text", title: title)
        if let style {
            (node.font, node.bold, node.weight, node.foreground) = (style.font, style.bold, style.weight, style.color)
            (node.paint, node.text) = (style.paint, style.settings)
            node.ordered = style.needsOrder
            if let label = style.label { node.label = label }
        }
        if !runs.isEmpty {
            node.parts = [runs.map(\.node)]
            node.ordered = true
        }
        return node
    }
}

/// The modifiers that most apps use. The linker takes whole files, so the others are in `TextStyle.swift`.
extension Text {
    func styled(_ change: (inout TextStyle) -> Void) -> Text {
        var text = self
        var style = style ?? TextStyle()
        change(&style)
        text.style = style
        return text
    }

    public func font(_ font: Font?) -> Text {
        if let font { font.checkSize() }
        return styled { $0.font = $0.font ?? font }
    }
    public func fontWeight(_ weight: Font.Weight?) -> Text {
        styled {
            guard $0.bold == nil else { return }
            ($0.bold, $0.weight) = (weight.isBold, weight)
            if weight.needsOrder { $0.needsOrder = true }
        }
    }
    public func bold() -> Text { bold(true) }
    public func bold(_ isActive: Bool) -> Text {
        styled { $0.bold = $0.bold ?? isActive }
    }

    public func foregroundColor(_ color: Color?) -> Text {
        guard let color else { return self }
        return foregroundStyle(color)
    }
    public func foregroundStyle(_ style: some ShapeStyle) -> Text {
        styled {
            guard $0.color == nil, $0.paint == nil else { return }
            switch style._paint {
            case .color(let color): $0.color = color
            case .json(let json):
                $0.paint = json
                $0.needsOrder = true
            }
        }
    }
    public func foregroundStyle(_ style: HierarchicalShapeStyle) -> Text {
        styled {
            guard $0.color == nil, $0.paint == nil else { return }
            $0.paint = style._paint.json
            if style.level > 2 { $0.needsOrder = true } else { $0.color = style.level == 1 ? .primary : .secondary }
        }
    }
}

/// What an app chose for one text. A `Text` keeps it so that its modifiers can return a `Text`, which `+` needs.
struct TextStyle: Equatable {
    var font: Font?
    var bold: Bool?
    var weight: Font.Weight?
    var color: Color?
    var paint: String?
    /// What VoiceOver reads instead.
    var label: String?
    var settings: [TextSetting] = []
    var needsOrder = false
}

/// A setting for the texts in a view, for `layout.py`. The value is JSON. Views inside inherit it unless they have their own.
struct TextSetting: Equatable {
    let key: String
    let value: String
}
