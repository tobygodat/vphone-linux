// The rules of swift-host/text.py for this engine. `Fit` holds the numbers of swift-host/font, written by patches.py.
import WebFoundation

private func between(_ points: [(Double, Double)], _ at: Double) -> Double {
    guard let index = points.firstIndex(where: { $0.0 >= at }) else { return points[points.count - 1].1 }
    if index == 0 { return points[0].1 }
    let (low, before) = points[index - 1], (high, after) = points[index]
    return before + (after - before) * (at - low) / (high - low)
}

struct Cut {
    let weight: Double
    let advances: [Int16]
}

struct OpenFont {
    let em: Double
    let chars: [UInt32]
    let first: [UInt8], second: [UInt8]
    let pairs: [Int16], columns: Int
    let cuts: [[Cut]]
    let place: [UInt32: Int]

    init(em: Double, chars: [UInt32], first: [UInt8], second: [UInt8], pairs: [Int16], columns: Int, cuts: [[Cut]]) {
        (self.em, self.chars, self.first, self.second) = (em, chars, first, second)
        (self.pairs, self.columns, self.cuts) = (pairs, columns, cuts)
        place = Dictionary(uniqueKeysWithValues: chars.enumerated().map { ($1, $0) })
    }
}

struct Correction {
    let scale: [(Double, Double)], spacing: [(Double, Double)], digit: [(Double, Double)]
    let space: Double
}

/// One design, weight, slant and size.
private final class Face {
    private struct Glyph { var width: Double, first: Int, second: Int }

    private let font: OpenFont
    private let other: Face?
    private let shares: [(advances: [Int16], share: Double)]
    private let scale: Double, spacing: Double, digit: Double, space: Double, size: Double
    private var known: [UInt32: Glyph] = [:]

    init(family: String, size: Double, weight: Double, italic: Bool, correction: Correction? = nil) {
        let serif = family == "system-serif", rounded = family == "system-rounded"
        font = serif ? Fit.serif : Fit.inter
        self.size = size
        let own = correction ?? (serif ? Fit.serifFit : Fit.defaultFit)
        if family == "system-monospaced" {
            (scale, spacing, digit, space) = (0, Fit.monospaced * size, 0, 0)
        } else {
            var (scale, spacing, digit) = (between(own.scale, weight), between(own.spacing, size), between(own.digit, size))
            if rounded {
                scale *= Fit.rounded.scale
                spacing += Fit.rounded.spacing
                digit = Fit.rounded.digit
            } else if italic && !serif {
                spacing += Fit.italic
            }
            (self.scale, self.spacing, self.digit, space) = (scale * size, spacing * size, digit * size, own.space * size)
        }
        let cut = serif || correction != nil ? 0 : rounded ? 1 : between(Fit.cut, size)
        let weights = font.cuts[0].map(\.weight)
        let index = max(1, min(weights.firstIndex { $0 >= weight } ?? weights.count, weights.count - 1))
        let part = max(0, min(1, (weight - weights[index - 1]) / (weights[index] - weights[index - 1])))
        var shares: [([Int16], Double)] = []
        for (table, share) in zip(font.cuts, [1 - cut, cut]) where share > 0 {
            for (place, side) in [(index - 1, 1 - part), (index, part)] where side > 0 {
                shares.append((table[place].advances, share * side / font.em))
            }
        }
        self.shares = shares
        // Serif text outside Source Serif takes Inter's advances with the serif correction.
        other = serif ? Face(family: "system", size: size, weight: weight, italic: false, correction: Fit.serifFit) : nil
    }

    private func glyph(_ scalar: Unicode.Scalar) -> Glyph {
        if let glyph = known[scalar.value] { return glyph }
        var glyph: Glyph
        if let index = font.place[scalar.value] {
            glyph = Glyph(width: shares.reduce(0) { $0 + Double($1.advances[index]) * $1.share } * scale + spacing + extra(scalar),
                          first: Int(font.first[index]), second: Int(font.second[index]))
        } else {
            let blank = font.place[32]!
            glyph = Glyph(width: other!.glyph(scalar).width, first: Int(font.first[blank]), second: Int(font.second[blank]))
        }
        known[scalar.value] = glyph
        return glyph
    }

    private func extra(_ scalar: Unicode.Scalar) -> Double {
        let type = scalar.properties.numericType
        return type == .decimal || type == .digit ? digit : scalar == " " ? space : 0
    }

    func width(_ text: String, tabular: Bool) -> Double {
        var width = 0.0, row: Int?
        func add(_ scalar: Unicode.Scalar) {
            if tabular, ("0"..."9").contains(scalar) {
                width += glyph("0").width
                row = nil
            } else if Fit.inter.place[scalar.value] != nil {
                let glyph = glyph(scalar)
                if let row { width += Double(font.pairs[row * font.columns + glyph.second]) * scale / font.em }
                width += glyph.width
                row = glyph.first
            } else {
                switch scalar.properties.generalCategory {
                case .nonspacingMark, .enclosingMark, .format, .control: break
                default: width += Fit.scripts[script(scalar)]! * size
                }
                row = nil
            }
        }
        for character in text {
            if isPicture(character) {
                width += between(Fit.emoji, size) * size
                row = nil
            } else {
                character.unicodeScalars.forEach(add)
            }
        }
        return width
    }
}

private func isPicture(_ character: Character) -> Bool {
    let scalars = character.unicodeScalars, first = scalars.first!.value
    if first < 0x2300 { return false }
    if 0x1F1E6...0x1F1FF ~= first { return scalars.count == 2 }
    if 0x1F000...0x1FAFF ~= first { return true }
    return (0x2300...0x27BF ~= first || 0x2B00...0x2BFF ~= first) && scalars.dropFirst().first?.value == 0xFE0F
}

private func script(_ scalar: Unicode.Scalar) -> String {
    Fit.ranges.first { $0.1...$0.2 ~= scalar.value }?.0 ?? "other"
}

private struct FaceKey: Hashable { let family: String, size: CGFloat, weight: Int, italic: Bool }
nonisolated(unsafe) private var faces: [FaceKey: Face] = [:]

public protocol VphoneFont {
    var ascent: Double { get }
    var descent: Double { get }
    var gap: Double { get }
    func contains(_ code: UInt32) -> Bool
    func shape(_ text: String, size: Double, tabular: Bool, context: OpaquePointer?, x: Double, y: Double, spacing: Double) -> Double
}

extension VphoneFont {
    public func runs(_ text: String) -> [(part: String, own: Bool)] {
        var runs: [(part: String, own: Bool)] = []
        for character in text {
            let own = character.unicodeScalars.allSatisfy { contains($0.value) }
            if runs.last?.own == own { runs[runs.count - 1].part.append(character) }
            else { runs.append((String(character), own)) }
        }
        return runs
    }
}

public enum VphoneText {
    nonisolated(unsafe) public static var appFont: ((String, Int, Bool) -> (any VphoneFont)?)?

    /// The width of one line in points, before it is rounded up to a pixel.
    public static func width(_ text: String, family: String, size: CGFloat, weight: Int, italic: Bool, tabular: Bool) -> CGFloat {
        if let font = appFont?(family, weight, italic) {
            return font.runs(text).reduce(0) { sum, run in
                sum + (run.own ? font.shape(run.part, size: size, tabular: tabular, context: nil, x: 0, y: 0, spacing: 0)
                     : width(run.part, family: "system", size: size, weight: weight, italic: italic, tabular: tabular))
            }
        }
        let key = FaceKey(family: family, size: size, weight: weight, italic: italic)
        if let face = faces[key] { return CGFloat(face.width(text, tabular: tabular)) }
        let face = Face(family: family, size: Double(size), weight: Double(weight), italic: italic)
        faces[key] = face
        return CGFloat(face.width(text, tabular: tabular))
    }

    /// Rounds up to a pixel of the phone, as iOS does with text sizes.
    public static func up(_ value: CGFloat) -> CGFloat { (value * 3 - 1e-6).rounded(.up) / 3 }

    static let slack: CGFloat = 0.01

    /// The height, baseline and pitch of a line, with the default host's gaps between text and what is beside it in a column.
    static func adjust(_ metrics: SystemFontMetrics, for font: ResolvedFont) -> SystemFontMetrics {
        guard font.profile == "iOS", font.family.hasPrefix("system") || CustomFontRegistry.metrics(for: font) == nil else { return metrics }
        var metrics = metrics
        if let face = appFont?(font.family, font.weight.value, font.italic) {
            metrics.unroundedLineHeight = font.size * (face.ascent + face.descent)
            metrics.lineHeight = up(metrics.unroundedLineHeight)
            metrics.baseline = font.size * face.ascent
            metrics.linePitch = metrics.unroundedLineHeight + font.size * face.gap
            metrics.textToText = 0
            metrics.spacingAbove = font.size * (face.descent + 0.13)
            metrics.spacingBelow = font.size * (face.descent + 0.40)
            return metrics
        }
        metrics.unroundedLineHeight = font.size * Fit.ratio
        metrics.lineHeight = up(metrics.unroundedLineHeight)
        metrics.baseline = font.size * Fit.ascent
        metrics.linePitch = metrics.unroundedLineHeight
        if let style = font.textStyle, let (size, pitch) = Fit.pitch["\(style)"] { metrics.linePitch = pitch * font.size / size }
        (metrics.textToText, metrics.spacingBelow, metrics.spacingAbove) = (2, 10.66, 6.43)
        return metrics
    }

    private static func isWord(_ character: Character) -> Bool { character.isLetter || character.isNumber || character == "_" }

    private static func isWide(_ character: Character) -> Bool {
        switch character.unicodeScalars.first!.value {
        case 0x2E80...0x2FFF, 0x3041...0x30FF, 0x3400...0x9FFF, 0xF900...0xFAFF: true
        default: false
        }
    }

    /// Whether a new line may start at this place, other than after a space.
    static func breaks(_ text: [Character], at index: Int) -> Bool {
        guard index > 0, index < text.count else { return false }
        let last = text[index - 1], next = text[index]
        switch last {
        case "/", "?", "\u{2014}": return isWord(next)
        case "-", "\u{2010}", "\u{2013}":
            var start = index - 1
            while start > 0, isWord(text[start - 1]) { start -= 1 }
            guard start < index - 1, start == 0 || text[start - 1] != "-" else { return false }
            var end = index
            while end < text.count, text[end].isLetter || text[end] == "_" && end > index { end += 1 }
            return end > index && (end == text.count || text[end] != "-" && !isWord(text[end]))
        default: return isWide(next) && (isWide(last) || "\u{3001}\u{3002}\u{FF0C}\u{FF01}\u{FF1F}".contains(last))
        }
    }
}
