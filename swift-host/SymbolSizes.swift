/// The frames of symbols by the rules of icons.py, for views that are measured while the app runs.
@MainActor enum SymbolSizes {
    private static let known: [Substring: (Double, Double)] = {
        var known: [Substring: (Double, Double)] = [:]
        for line in symbolTable.description.split(separator: "\n") {
            let words = line.split(separator: " ")
            let size = (Double(words[0])!, Double(words[1])!)
            for name in words.dropFirst(2) { known[name] = size }
        }
        return known
    }()
    /// What the weight of the font adds to each side, for a font of one point.
    private static let growth = [-0.057, -0.045, -0.019, 0, 0.016, 0.029, 0.045, 0.07, 0.092]

    /// The name with each variant that iOS has a symbol for, or is likely to.
    private static func varied(_ name: String, _ variants: [String]) -> String {
        var name = name
        for ending in ["slash", "circle", "square", "rectangle", "fill"] where variants.contains(ending) {
            let isLikely = ending == "circle" && !name.contains(".fill") || ending == "fill" && name.hasSuffix(".circle")
            let isKnown = known["\(name).\(ending)"].map { $0 != (0, 0) }
            if isKnown ?? (isLikely && known[name[...]] != nil) { name += ".\(ending)" }
        }
        return name
    }

    /// A resizable symbol has less room around it.
    static func size(_ name: String, _ face: Typeface, isResizable: Bool = false) -> Size {
        let look = face.look
        let name = varied(name, look?.variants?.endings ?? [])
        let base = name.hasSuffix(".fill") ? name.dropLast(5) : name[...]
        let parts = name.split(separator: ".").dropFirst()
        func frame(_ name: Substring) -> (Double, Double)? { known[name].flatMap { $0.0 == 0 ? nil : $0 } }
        if let exact = known[name[...]], exact == (0, 0) { return Size(width: 0, height: 0) }
        let (width, height) = frame(name[...]) ?? frame(base) ?? (parts.contains("circle") || parts.contains("square") ? (59, 59) : (62, 58))
        let scale = switch look?.scale { case .small: 0.797; case .large: 1.286; default: 1.0 }
        let more = growth[max(0, min(Int(face.weight / 100) - 1, 8))]
        func side(_ side: Double, _ less: Double) -> Double {
            (max(side / 51 + more - (isResizable ? less : 0), 0.05) * face.size * scale * 3).rounded(.toNearestOrEven) / 3
        }
        return Size(width: side(width, 0.2), height: side(height, 0.16))
    }
}
