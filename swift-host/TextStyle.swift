import FoundationEssentials

public enum TextAlignment: String, Hashable, CaseIterable, Sendable { case leading, center, trailing }

extension [TextSetting] {
    /// The inner choice wins.
    mutating func set(_ key: String, _ value: String) {
        if !contains(where: { $0.key == key }) { append(TextSetting(key: key, value: value)) }
    }
}

extension TextStyle {
    mutating func set(_ key: String, _ value: String) {
        settings.set(key, value)
        needsOrder = true
    }

    mutating func fill(from outer: TextStyle?) {
        guard let outer else { return }
        font = font ?? outer.font
        if bold == nil { (bold, weight) = (outer.bold, outer.weight) }
        if color == nil, paint == nil { (color, paint) = (outer.color, outer.paint) }
        for setting in outer.settings { settings.set(setting.key, setting.value) }
    }
}

extension Text {
    public static func + (first: Text, second: Text) -> Text {
        var text = Text(verbatim: first.title + second.title)
        text.runs = [first, second].flatMap { part in
            part.runs.isEmpty ? [part] : part.runs.map { run in run.styled { $0.fill(from: part.style) } }
        }
        #if VPHONE_VIEW_LOCALE
        if first.localized != nil || second.localized != nil {
            text.localized = { locale in first.resolved(for: locale) + second.resolved(for: locale) }
        }
        #endif
        return text
    }

    public func fontDesign(_ design: Font.Design?) -> Text { styled { if let design { $0.set("design", "\"\(design.rawValue)\"") } } }
    public func italic() -> Text { italic(true) }
    public func italic(_ isActive: Bool) -> Text { styled { $0.set("slanted", "\(isActive)") } }
    public func monospaced(_ isActive: Bool = true) -> Text { isActive ? fontDesign(.monospaced) : self }
    public func monospacedDigit() -> Text { styled { $0.set("monospacedDigit", "true") } }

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
        text.set(key, value)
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
        if let parts {
            let parts = parts.map(recased)
            self.parts = parts
            if kind == "progress" { title = Node.title(of: parts) }
        }
        if let content {
            self.content = recased(content)
            if let shown = Node.title(of: [self.content!]) { title = shown }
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
        modify { $0.bold = $0.bold ?? isActive }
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
