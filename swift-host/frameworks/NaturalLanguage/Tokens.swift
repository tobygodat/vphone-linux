import Foundation

public enum NLTokenUnit: Int, Sendable { case word, sentence, paragraph, document }

/// Splits text by rules, without the dictionaries that Apple has: Chinese is split into single characters, Japanese where the
/// script changes, and Thai only at spaces.
open class NLTokenizer: NSObject, @unchecked Sendable {
    public struct Attributes: OptionSet, Hashable, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let numeric = Self(rawValue: 1), symbolic = Self(rawValue: 2), emoji = Self(rawValue: 4)
    }

    public let unit: NLTokenUnit
    open var string: String? { didSet { found = nil } }
    private var found: [Range<String.Index>]?

    public init(unit: NLTokenUnit) { self.unit = unit }
    open func setLanguage(_ language: NLLanguage) {}

    private var all: [Range<String.Index>] {
        if let found { return found }
        let ranges = TextUnits.ranges(of: unit, in: string ?? "")
        found = ranges
        return ranges
    }

    open func tokenRange(at index: String.Index) -> Range<String.Index> {
        all.first { $0.contains(index) } ?? index..<index
    }
    /// The whole tokens that the range touches.
    open func tokenRange(for range: Range<String.Index>) -> Range<String.Index> {
        let touched = all.filter { $0.overlaps(range) }
        guard let first = touched.first, let last = touched.last else { return range.lowerBound..<range.lowerBound }
        return first.lowerBound..<last.upperBound
    }
    open func tokens(for range: Range<String.Index>) -> [Range<String.Index>] { all.filter { $0.overlaps(range) } }
    open func enumerateTokens(in range: Range<String.Index>, using block: (Range<String.Index>, Attributes) -> Bool) {
        guard let string else { return }
        for token in tokens(for: range) where !block(token, unit == .word ? TextUnits.attributes(of: string[token]) : []) { return }
    }
}

enum TextUnits {
    static func ranges(of unit: NLTokenUnit, in text: String) -> [Range<String.Index>] {
        switch unit {
        case .word: words(in: text)
        case .sentence: paragraphs(in: text).flatMap { sentences(in: text[$0]) }
        case .paragraph: paragraphs(in: text)
        case .document: text.isEmpty ? [] : [text.startIndex..<text.endIndex]
        }
    }

    static func attributes(of token: Substring) -> NLTokenizer.Attributes {
        if token.first.map(isEmoji) == true { return .emoji }
        guard token.contains(where: isDigit) else { return [] }
        return token.contains { $0 == "." || $0 == "," } ? [.numeric, .symbolic] : .numeric
    }

    static func isDigit(_ character: Character) -> Bool { character.unicodeScalars.first?.properties.generalCategory == .decimalNumber }
    static func isEmoji(_ character: Character) -> Bool {
        guard let first = character.unicodeScalars.first, !first.isASCII else { return false }
        return first.properties.isEmojiPresentation || (first.properties.isEmoji && character.unicodeScalars.contains("\u{FE0F}"))
    }
    static func isWord(_ character: Character) -> Bool { character.isLetter || character.isNumber }

    private enum Script { case han, hiragana, katakana, other }
    private static func script(_ character: Character) -> Script {
        switch LanguageGuess.script(of: character.unicodeScalars.first!) {
        case .han?: .han
        case .kana?: character.unicodeScalars.first!.value < 0x30A0 ? .hiragana : .katakana
        default: .other
        }
    }

    static func words(in text: String) -> [Range<String.Index>] {
        var words: [Range<String.Index>] = []
        let japanese = text.unicodeScalars.contains { (0x3041...0x30FF).contains($0.value) }
        var at = text.startIndex
        while at < text.endIndex {
            let start = at, first = text[at]
            at = text.index(after: at)
            guard isWord(first) else {
                if isEmoji(first) { words.append(start..<at) }
                continue
            }
            let script = script(first)
            var last = first
            while at < text.endIndex {
                let next = text[at], after = text.index(after: at)
                if isWord(next) {
                    let same = self.script(next)
                    guard same == script, script != .han || japanese else { break }
                } else {
                    guard after < text.endIndex, script == .other else { break }
                    let following = text[after]
                    let joins = (next == "'" || next == "’") ? last.isLetter && following.isLetter
                        : (next == "." || next == ",") && isDigit(last) && isDigit(following)
                    guard joins else { break }
                }
                (last, at) = (next, after)
            }
            words.append(start..<at)
        }
        return words
    }

    /// A paragraph keeps the line break that ends it.
    static func paragraphs(in text: String) -> [Range<String.Index>] {
        var paragraphs: [Range<String.Index>] = [], start = text.startIndex, at = start
        while at < text.endIndex {
            let ends = text[at].isNewline
            at = text.index(after: at)
            if ends || at == text.endIndex { paragraphs.append(start..<at); start = at }
        }
        return paragraphs
    }

    private static let shortened: Set<String> = ["Dr", "Mr", "Mrs", "Ms", "Prof", "Sr", "Jr", "St", "Gen", "Col", "Capt", "Lt", "Sgt", "Rev", "Hon", "vs"]

    static func isShortened(_ word: Substring) -> Bool { shortened.contains(String(word)) }

    /// A sentence keeps the spaces after it.
    static func sentences(in text: Substring) -> [Range<String.Index>] {
        var sentences: [Range<String.Index>] = [], start = text.startIndex, at = start
        while at < text.endIndex {
            let mark = text[at]
            var end = text.index(after: at)
            defer { at = end }
            guard ".!?…。！？｡".contains(mark) else { continue }
            var dots = mark == "."
            while end < text.endIndex, ".!?…。！？｡".contains(text[end]) { dots = dots && text[end] == "."; end = text.index(after: end) }
            while end < text.endIndex, "\"'”’»)]」』".contains(text[end]) { end = text.index(after: end) }
            let spaces = end
            while end < text.endIndex, text[end].isWhitespace { end = text.index(after: end) }
            guard end < text.endIndex else { break }
            if dots {
                if spaces == end || text[end].isLowercase { continue }
                let word = text[start..<at].reversed().prefix { $0.isLetter }
                if shortened.contains(String(word.reversed())) { continue }
            }
            sentences.append(start..<end)
            start = end
        }
        if start < text.endIndex { sentences.append(start..<text.endIndex) }
        return sentences
    }
}
