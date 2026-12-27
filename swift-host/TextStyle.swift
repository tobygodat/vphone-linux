import FoundationEssentials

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
    }

    public enum TruncationMode: String, Sendable { case head, middle, tail }

    let title: String
    private var style = TextStyle()
    /// The texts that `+` joined, each with its own style.
    private var runs: [Text] = []

    @_disfavoredOverload public init(_ title: String) { self.title = title }
    public init(verbatim title: String) { self.title = title }

    public var body: Group { return Group([node]) }

    private var node: Node {
        var node = Node(kind: "text", title: title)
        (node.font, node.bold, node.foreground, node.paint, node.text) = (style.font, style.bold, style.color, style.paint, style.keys)
        node.ordered = style.needsOrder
        if !runs.isEmpty {
            node.runs = runs.map(\.node)
            node.ordered = true
        }
        return node
    }

    func styled(_ change: (inout TextStyle) -> Void) -> Text {
        var text = self
        change(&text.style)
        return text
    }

    public static func + (first: Text, second: Text) -> Text {
        var text = Text(verbatim: first.title + second.title)
        text.runs = [first, second].flatMap { part in
            part.runs.isEmpty ? [part] : part.runs.map { run in run.styled { $0.fill(from: part.style) } }
        }
        return text
    }
}

public enum TextAlignment: String, Hashable, CaseIterable, Sendable { case leading, center, trailing }

/// What an app chose for one text. A `Text` keeps it so that its modifiers can return a `Text`, which `+` needs.
struct TextStyle: Hashable {
    var font: Font?
    var bold: Bool?
    var color: Color?
    var paint: String?
    /// Keys and values in JSON, for `layout.py`. The views inside inherit each one unless they have their own.
    var keys: [String: String] = [:]
    var needsOrder = false

    mutating func set(_ key: String, _ value: String) {
        if keys[key] == nil { keys[key] = value }
        needsOrder = true
    }

    mutating func weigh(_ weight: Font.Weight) {
        bold = weight.rawValue >= Font.Weight.semibold.rawValue
        keys["weight"] = "\(weight.rawValue)"
    }

    mutating func fill(from outer: TextStyle) {
        font = font ?? outer.font
        if bold == nil { (bold, keys["weight"]) = (outer.bold, outer.keys["weight"]) }
        if color == nil, paint == nil { (color, paint) = (outer.color, outer.paint) }
        keys.merge(outer.keys) { own, _ in own }
    }
}

extension Text {
    public func font(_ font: Font?) -> Text { styled { $0.font = $0.font ?? font } }
    public func fontWeight(_ weight: Font.Weight?) -> Text { styled { if let weight { $0.weigh(weight) } } }
    public func fontDesign(_ design: Font.Design?) -> Text { styled { if let design { $0.set("design", "\"\(design.rawValue)\"") } } }
    public func bold() -> Text { bold(true) }
    public func bold(_ isActive: Bool) -> Text {
        styled {
            $0.bold = isActive
            $0.keys["weight"] = nil
        }
    }
    public func italic() -> Text { italic(true) }
    public func italic(_ isActive: Bool) -> Text { styled { $0.set("slanted", "\(isActive)") } }
    public func monospaced(_ isActive: Bool = true) -> Text { isActive ? fontDesign(.monospaced) : self }
    public func monospacedDigit() -> Text { styled { $0.set("monospacedDigit", "true") } }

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

    public func underline(_ isActive: Bool = true, pattern: LineStyle.Pattern = .solid, color: Color? = nil) -> Text {
        styled { $0.set("underline", isActive ? Self.line(pattern, color) : "null") }
    }
    public func strikethrough(_ isActive: Bool = true, pattern: LineStyle.Pattern = .solid, color: Color? = nil) -> Text {
        styled { $0.set("strikethrough", isActive ? Self.line(pattern, color) : "null") }
    }
    public func kerning(_ kerning: Double) -> Text { styled { $0.set("kerning", length(kerning)) } }
    public func tracking(_ tracking: Double) -> Text { styled { $0.set("tracking", length(tracking)) } }
    public func baselineOffset(_ offset: Double) -> Text { styled { $0.set("baselineOffset", length(offset)) } }

    fileprivate static func line(_ pattern: LineStyle.Pattern, _ color: Color?) -> String {
        "[\"\(pattern.name)\",\(color.map { "\"\($0.rawValue)\"" } ?? "null")]"
    }
}

@MainActor private func checked(_ value: Double, in range: ClosedRange<Double> = -10_000...10_000, for name: String) -> Double {
    if range.contains(value) { return value }
    Host.unsupported = "Use a number from \(range.lowerBound) to \(range.upperBound) for \(name)."
    return 0
}

private func length(_ value: Double) -> String { value.isFinite ? "\(min(max(value, -10_000), 10_000))" : "0.0" }

extension Node {
    /// The inner choice wins, and views inside inherit it.
    mutating func setText(_ key: String, _ value: String) {
        if text[key] == nil { text[key] = value }
        ordered = true
    }

    /// Changes the case of every text inside that has no choice of its own.
    mutating func recase(_ choice: Text.Case?) {
        guard !hasCase else { return }
        hasCase = true
        if !isSymbol, kind != "field", let title, kind != "progress" {
            self.title = choice == .uppercase ? title.uppercased() : choice == .lowercase ? title.lowercased() : title
        }
        func recased(_ nodes: [Node]) -> [Node] {
            nodes.map { node in
                var node = node
                node.recase(choice)
                return node
            }
        }
        children = children.map(recased)
        runs = runs.map(recased)
        if let parts {
            self.parts = parts.map(recased)
            title = Node.title(of: self.parts!)
        }
        steps = steps.map { step in
            switch step {
            case .behind(let nodes, let alignment): .behind(recased(nodes), alignment)
            case .front(let nodes, let alignment): .front(recased(nodes), alignment)
            default: step
            }
        }
    }
}

extension View {
    private func text(_ key: String, _ value: String) -> Group { modify { $0.setText(key, value) } }

    private func limit(_ least: Int?, _ most: Int?) -> Group {
        if let least, let most, least > most || most < 1 {
            Host.unsupported = "Use a line limit of at least 1, with its lowest value first."
        }
        return text("lines", "[\(least.map { "\(min(max($0, 1), 10_000))" } ?? "null"),\(most.map { "\(min(max($0, 1), 10_000))" } ?? "null")]")
    }

    public func lineLimit(_ number: Int?) -> some View { limit(nil, number.map { max($0, 1) }) }
    public func lineLimit(_ limit: PartialRangeFrom<Int>) -> some View { self.limit(limit.lowerBound, nil) }
    public func lineLimit(_ limit: PartialRangeThrough<Int>) -> some View { self.limit(nil, limit.upperBound) }
    public func lineLimit(_ limit: ClosedRange<Int>) -> some View { self.limit(limit.lowerBound, limit.upperBound) }
    public func lineLimit(_ limit: Int, reservesSpace: Bool) -> some View { self.limit(reservesSpace ? limit : nil, limit) }

    public func multilineTextAlignment(_ alignment: TextAlignment) -> some View { text("textAlignment", "\"\(alignment.rawValue)\"") }
    public func lineSpacing(_ spacing: Double) -> some View {
        text("lineSpacing", "\(checked(spacing, in: 0...10_000, for: "lineSpacing"))")
    }
    public func minimumScaleFactor(_ factor: Double) -> some View { text("minimumScale", "\(factor > 0 ? min(factor, 1) : 1)") }
    public func truncationMode(_ mode: Text.TruncationMode) -> some View { text("truncation", "\"\(mode.rawValue)\"") }
    /// The host never tightens text to make it fit, so this has no effect.
    public func allowsTightening(_ flag: Bool) -> some View { self }
    public func textCase(_ textCase: Text.Case?) -> some View { modify { $0.recase(textCase) } }

    public func bold(_ isActive: Bool) -> some View {
        modify {
            $0.bold = isActive
            $0.text["weight"] = nil
        }
    }
    public func italic(_ isActive: Bool = true) -> some View { text("slanted", "\(isActive)") }
    @ViewBuilder public func fontDesign(_ design: Font.Design?) -> some View {
        if let design { text("design", "\"\(design.rawValue)\"") } else { self }
    }
    public func monospaced(_ isActive: Bool = true) -> some View { fontDesign(isActive ? .monospaced : nil) }
    public func monospacedDigit() -> some View { text("monospacedDigit", "true") }
    public func underline(_ isActive: Bool = true, pattern: Text.LineStyle.Pattern = .solid, color: Color? = nil) -> some View {
        text("underline", isActive ? Text.line(pattern, color) : "null")
    }
    public func strikethrough(_ isActive: Bool = true, pattern: Text.LineStyle.Pattern = .solid, color: Color? = nil) -> some View {
        text("strikethrough", isActive ? Text.line(pattern, color) : "null")
    }
    public func kerning(_ kerning: Double) -> some View { text("kerning", "\(checked(kerning, for: "kerning"))") }
    public func tracking(_ tracking: Double) -> some View { text("tracking", "\(checked(tracking, for: "tracking"))") }
    public func baselineOffset(_ offset: Double) -> some View { text("baselineOffset", "\(checked(offset, for: "baselineOffset"))") }
}
