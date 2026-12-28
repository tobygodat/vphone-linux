import Foundation
@_spi(Resources) import SwiftUI

public struct NLTagScheme: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public static let tokenType = Self("TokenType"), lexicalClass = Self("LexicalClass"), nameType = Self("NameType")
    public static let nameTypeOrLexicalClass = Self("NameTypeOrLexicalClass"), lemma = Self("Lemma"), language = Self("Language")
    public static let script = Self("Script"), sentimentScore = Self("SentimentScore")
}

public struct NLTag: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public static let word = Self("Word"), punctuation = Self("Punctuation"), whitespace = Self("Whitespace"), other = Self("Other")
    public static let noun = Self("Noun"), verb = Self("Verb"), adjective = Self("Adjective"), adverb = Self("Adverb")
    public static let pronoun = Self("Pronoun"), determiner = Self("Determiner"), particle = Self("Particle")
    public static let preposition = Self("Preposition"), number = Self("Number"), conjunction = Self("Conjunction")
    public static let interjection = Self("Interjection"), classifier = Self("Classifier"), idiom = Self("Idiom"), otherWord = Self("OtherWord")
    public static let sentenceTerminator = Self("SentenceTerminator"), openQuote = Self("OpenQuote"), closeQuote = Self("CloseQuote")
    public static let openParenthesis = Self("OpenParenthesis"), closeParenthesis = Self("CloseParenthesis"), wordJoiner = Self("WordJoiner")
    public static let dash = Self("Dash"), otherPunctuation = Self("Punctuation"), paragraphBreak = Self("ParagraphBreak")
    public static let otherWhitespace = Self("Whitespace")
    public static let personalName = Self("PersonalName"), placeName = Self("PlaceName"), organizationName = Self("OrganizationName")
}

/// Tells words, punctuation and spaces apart. It knows no nouns, verbs, names, base forms or moods: those need Apple's models.
open class NLTagger: NSObject, @unchecked Sendable {
    public struct Options: OptionSet, Hashable, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let omitWords = Self(rawValue: 1), omitPunctuation = Self(rawValue: 2), omitWhitespace = Self(rawValue: 4)
        public static let omitOther = Self(rawValue: 8), joinNames = Self(rawValue: 16), joinContractions = Self(rawValue: 32)
    }
    public enum AssetsResult: Int, Sendable { case available, notAvailable, error }

    public let tagSchemes: [NLTagScheme]
    open var string: String? { didSet { language = nil } }
    private var language: NLLanguage?

    public init(tagSchemes: [NLTagScheme]) { self.tagSchemes = tagSchemes }

    open class func availableTagSchemes(for unit: NLTokenUnit, language: NLLanguage) -> [NLTagScheme] {
        unit == .word ? [.tokenType, .language, .script] : [.language, .script]
    }
    open class func requestAssets(for language: NLLanguage, tagScheme: NLTagScheme, completionHandler: @escaping @Sendable (AssetsResult, (any Error)?) -> Void) {
        let result: AssetsResult = availableTagSchemes(for: .word, language: language).contains(tagScheme) ? .available : .notAvailable
        DispatchQueue.global().async { completionHandler(result, nil) }
    }
    open class func requestAssets(for language: NLLanguage, tagScheme: NLTagScheme) async throws -> AssetsResult {
        availableTagSchemes(for: .word, language: language).contains(tagScheme) ? .available : .notAvailable
    }

    open var dominantLanguage: NLLanguage? { language ?? string.flatMap { NLLanguageRecognizer.dominantLanguage(for: $0) } }
    open func setLanguage(_ language: NLLanguage, range: Range<String.Index>) { self.language = language }

    open func tokenRange(at index: String.Index, unit: NLTokenUnit) -> Range<String.Index> { tag(at: index, unit: unit, scheme: .tokenType).1 }
    open func tokenRange(for range: Range<String.Index>, unit: NLTokenUnit) -> Range<String.Index> {
        let touched = pieces(unit, joined: false).filter { $0.range.overlaps(range) }
        guard let first = touched.first, let last = touched.last else { return range.lowerBound..<range.lowerBound }
        return first.range.lowerBound..<last.range.upperBound
    }
    open func tag(at index: String.Index, unit: NLTokenUnit, scheme: NLTagScheme) -> (NLTag?, Range<String.Index>) {
        guard let piece = pieces(unit, joined: false).first(where: { $0.range.contains(index) }) else { return (nil, index..<index) }
        return (tag(piece, unit, scheme), piece.range)
    }
    open func tags(in range: Range<String.Index>, unit: NLTokenUnit, scheme: NLTagScheme, options: Options = []) -> [(NLTag?, Range<String.Index>)] {
        pieces(unit, joined: options.contains(.joinContractions)).filter { piece in
            let left: Options = switch piece.kind {
            case .word: .omitWords
            case .punctuation: .omitPunctuation
            case .whitespace: .omitWhitespace
            default: .omitOther
            }
            return piece.range.overlaps(range) && (unit != .word || !options.contains(left))
        }.map { (tag($0, unit, scheme), $0.range) }
    }
    open func enumerateTags(in range: Range<String.Index>, unit: NLTokenUnit, scheme: NLTagScheme, options: Options = [],
                            using block: (NLTag?, Range<String.Index>) -> Bool) {
        for (tag, range) in tags(in: range, unit: unit, scheme: scheme, options: options) where !block(tag, range) { return }
    }
    open func tagHypotheses(at index: String.Index, unit: NLTokenUnit, scheme: NLTagScheme, maximumCount: Int) -> ([String: Double], Range<String.Index>) {
        let (tag, range) = tag(at: index, unit: unit, scheme: scheme)
        return (maximumCount > 0 ? tag.map { [$0.rawValue: 1] } ?? [:] : [:], range)
    }

    private struct Piece { let range: Range<String.Index>, kind: NLTag }

    private func tag(_ piece: Piece, _ unit: NLTokenUnit, _ scheme: NLTagScheme) -> NLTag? {
        let text = string?[piece.range] ?? ""
        switch scheme {
        case .tokenType: return unit == .word ? piece.kind : nil
        case .language: return dominantLanguage.map { NLTag($0.rawValue) }
        case .script: return LanguageGuess.code(for: text).map { NLTag($0) }
        case .lemma, .sentimentScore:
            unknown(scheme)
            return scheme == .lemma ? nil : NLTag("0.0")
        default:
            unknown(scheme)
            guard unit == .word else { return nil }
            if piece.kind != .word { return piece.kind }
            return scheme != .nameType && text.allSatisfy { $0.isNumber || $0 == "." || $0 == "," } ? .number : .otherWord
        }
    }
    private func unknown(_ scheme: NLTagScheme) {
        reached("NLTagger", "there is no language model, so \(scheme.rawValue) finds nothing")
    }

    private func pieces(_ unit: NLTokenUnit, joined: Bool) -> [Piece] {
        guard let string else { return [] }
        guard unit == .word else { return TextUnits.ranges(of: unit, in: string).map { Piece(range: $0, kind: .other) } }
        var pieces: [Piece] = [], words = TextUnits.words(in: string)[...], at = string.startIndex
        while at < string.endIndex {
            while let first = words.first, first.lowerBound < at { words.removeFirst() }
            let character = string[at]
            var end = string.index(after: at)
            if let word = words.first, word.lowerBound == at, !TextUnits.isEmoji(character) {
                end = word.upperBound
                // "bar.com", "U.S." and "snake_case" are one word here, unlike for NLTokenizer.
                var dotted = false
                while end < string.endIndex, "._".contains(string[end]) {
                    let next = string.index(after: end)
                    guard let word = words.first(where: { $0.lowerBound >= next }), word.lowerBound == next else { break }
                    dotted = dotted || (string[end] == "." && string.index(after: word.lowerBound) == word.upperBound)
                    end = word.upperBound
                }
                if end < string.endIndex, string[end] == ".", dotted || TextUnits.isShortened(string[at..<end]) { end = string.index(after: end) }
                if !joined, let split = Self.contraction(string[at..<end]) {
                    pieces.append(Piece(range: at..<split, kind: .word))
                    at = split
                }
                pieces.append(Piece(range: at..<end, kind: .word))
            } else if character.isWhitespace {
                while !character.isNewline, end < string.endIndex, string[end].isWhitespace, !string[end].isNewline { end = string.index(after: end) }
                pieces.append(Piece(range: at..<end, kind: .whitespace))
            } else {
                let marks = character.isPunctuation
                while marks, end < string.endIndex, string[end] == character, character == "." { end = string.index(after: end) }
                pieces.append(Piece(range: at..<end, kind: marks ? .punctuation : .other))
            }
            at = end
        }
        return pieces
    }

    /// Where "It's" and "don't" come apart: "It" and "'s", "do" and "n't".
    private static func contraction(_ word: Substring) -> String.Index? {
        let text = word.lowercased().replacingOccurrences(of: "’", with: "'")
        for ending in ["n't", "'s", "'re", "'ve", "'ll", "'d", "'m"] where text.hasSuffix(ending) && text.count > ending.count {
            return word.index(word.endIndex, offsetBy: -ending.count)
        }
        return nil
    }
}

func reached(_ call: String, _ note: String) {
    if Thread.isMainThread { MainActor.assumeIsolated { SideEffects.reached(call, note) } } else {
        DispatchQueue.main.async { SideEffects.reached(call, note) }
    }
}

public enum NLDistanceType: Int, Sendable { case cosine }
public typealias NLDistance = Double

/// The meaning of words as numbers. The device has no such model for any language.
open class NLEmbedding: NSObject, @unchecked Sendable {
    override init() {}
    private static func missing() -> NLEmbedding? {
        reached("NLEmbedding", "the device has no model for any language, so it is nil")
        return nil
    }
    open class func wordEmbedding(for language: NLLanguage) -> NLEmbedding? { missing() }
    open class func wordEmbedding(for language: NLLanguage, revision: Int) -> NLEmbedding? { missing() }
    open class func sentenceEmbedding(for language: NLLanguage) -> NLEmbedding? { missing() }
    open class func sentenceEmbedding(for language: NLLanguage, revision: Int) -> NLEmbedding? { missing() }
    open class func supportedRevisions(for language: NLLanguage) -> IndexSet { [] }
    open class func supportedSentenceEmbeddingRevisions(for language: NLLanguage) -> IndexSet { [] }
    open class func currentRevision(for language: NLLanguage) -> Int { 0 }
    open class func currentSentenceEmbeddingRevision(for language: NLLanguage) -> Int { 0 }

    open var dimension: Int { 0 }
    open var vocabularySize: Int { 0 }
    open var language: NLLanguage? { nil }
    open var revision: Int { 0 }
    open func contains(_ string: String) -> Bool { false }
    open func vector(for string: String) -> [Double]? { nil }
    /// Apple answers 2, the largest distance, for a word it doesn't know.
    open func distance(between firstString: String, and secondString: String, distanceType: NLDistanceType = .cosine) -> NLDistance { 2 }
    open func neighbors(for string: String, maximumCount: Int, distanceType: NLDistanceType = .cosine) -> [(String, NLDistance)] { [] }
    open func neighbors(for vector: [Double], maximumCount: Int, distanceType: NLDistanceType = .cosine) -> [(String, NLDistance)] { [] }
    open func enumerateNeighbors(for string: String, maximumCount: Int, distanceType: NLDistanceType = .cosine, using block: (String, NLDistance) -> Bool) {}
}
