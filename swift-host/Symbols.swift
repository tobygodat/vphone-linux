import FoundationEssentials

public enum SymbolRenderingMode: String, Sendable, Encodable { case monochrome, hierarchical, palette, multicolor }

/// Other forms of a symbol, such as `.circle.fill`.
public struct SymbolVariants: Hashable, Sendable {
    let endings: [String]
    private init(_ endings: [String]) { self.endings = endings }

    public static let none = Self([])
    public static let circle = Self(["circle"])
    public static let square = Self(["square"])
    public static let rectangle = Self(["rectangle"])
    public static let fill = Self(["fill"])
    public static let slash = Self(["slash"])

    func inside(_ outer: Self?) -> Self {
        guard let outer, !endings.isEmpty else { return self }
        return Self(outer.endings + endings.filter { !outer.endings.contains($0) })
    }

    public var circle: Self { Self(endings + ["circle"]) }
    public var square: Self { Self(endings + ["square"]) }
    public var rectangle: Self { Self(endings + ["rectangle"]) }
    public var fill: Self { Self(endings + ["fill"]) }
    public var slash: Self { Self(endings + ["slash"]) }
}

/// How to draw the symbols in a view. `icons.py` finds the icons, so nothing here knows which exist.
final class SymbolLook: Note {
    let mode: SymbolRenderingMode?
    let scale: Image.Scale?
    let variants: SymbolVariants?

    init(mode: SymbolRenderingMode? = nil, scale: Image.Scale? = nil, variants: SymbolVariants? = nil) {
        (self.mode, self.scale, self.variants) = (mode, scale, variants)
    }

    /// What an outer modifier asks for, where this has no value of its own. Variants add up, unless the inner one is `.none`.
    func inside(_ outer: SymbolLook) -> SymbolLook {
        SymbolLook(mode: mode ?? outer.mode, scale: scale ?? outer.scale, variants: variants?.inside(outer.variants) ?? outer.variants)
    }

    override func json() -> String {
        var json = ""
        if let mode { json += ",\"symbolMode\":\"\(mode.rawValue)\"" }
        if let scale { json += ",\"symbolScale\":\"\(scale)\"" }
        if let variants { json += ",\"symbolVariant\":\"\(variants.endings.isEmpty ? "none" : variants.endings.joined(separator: "."))\"" }
        return json
    }
}

extension Image {
    public enum Scale: Hashable, Sendable { case small, medium, large }
}

extension View {
    private func look(_ new: SymbolLook) -> Group {
        modify { $0.look = ($0.look as? SymbolLook)?.inside(new) ?? new }
    }

    public func symbolRenderingMode(_ mode: SymbolRenderingMode?) -> some View {
        look(SymbolLook(mode: mode)).modify { if let mode { $0.symbol?.mode = mode } }
    }
    public func imageScale(_ scale: Image.Scale) -> some View { look(SymbolLook(scale: scale)) }
    public func symbolVariant(_ variant: SymbolVariants) -> some View { look(SymbolLook(variants: variant)) }
}
