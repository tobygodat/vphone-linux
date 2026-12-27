@_exported import Foundation
@_spi(Resources) import SwiftUI

private func reportResource(_ problem: String) {
    if Thread.isMainThread { MainActor.assumeIsolated { rejectResource(problem) } }
    else { Task { @MainActor in rejectResource(problem) } }
}

public struct LocalizedStringKey: ExpressibleByStringInterpolation, Equatable, Sendable {
    enum Argument: Equatable, Sendable {
        case text(String)
        case integer(Int64)
        case unsigned(UInt64)
        case real(Double)
        case key(LocalizedStringKey)
    }

    let key: String
    let arguments: [Argument]

    public init(_ value: String) {
        key = value
        arguments = []
    }

    public init(stringLiteral value: String) { self.init(value) }

    public init(stringInterpolation: StringInterpolation) {
        key = stringInterpolation.arguments.isEmpty ? stringInterpolation.plain : stringInterpolation.format
        arguments = stringInterpolation.arguments
    }

    public struct StringInterpolation: StringInterpolationProtocol, Sendable {
        var plain = ""
        var format = ""
        var arguments: [Argument] = []

        public init(literalCapacity: Int, interpolationCount: Int) {}

        public mutating func appendLiteral(_ literal: String) {
            plain += literal
            format += literal.replacingOccurrences(of: "%", with: "%%")
        }

        private mutating func append(_ argument: Argument, _ specifier: String) {
            format += specifier
            arguments.append(argument)
        }

        public mutating func appendInterpolation(_ value: String) { append(.text(value), "%@") }
        public mutating func appendInterpolation(_ value: LocalizedStringKey) { append(.key(value), "%@") }
        @_disfavoredOverload public mutating func appendInterpolation<T>(_ value: T) { append(.text(String(describing: value)), "%@") }
        public mutating func appendInterpolation<T: SignedInteger & FixedWidthInteger>(_ value: T, specifier: String? = nil) {
            append(.integer(Int64(value)), specifier ?? (T.bitWidth > 32 ? "%lld" : "%d"))
        }
        public mutating func appendInterpolation<T: UnsignedInteger & FixedWidthInteger>(_ value: T, specifier: String? = nil) {
            append(.unsigned(UInt64(value)), specifier ?? (T.bitWidth > 32 ? "%llu" : "%u"))
        }
        public mutating func appendInterpolation(_ value: Double, specifier: String = "%lf") { append(.real(value), specifier) }
        public mutating func appendInterpolation(_ value: Float, specifier: String = "%f") { append(.real(Double(value)), specifier) }
        public mutating func appendInterpolation<F: FormatStyle>(_ value: F.FormatInput, format: F) where F.FormatOutput == String {
            append(.text(format.locale(StringTables.main.locale).format(value)), "%@")
        }
    }

    func resolved(table: String? = nil, bundle: Bundle? = nil, fallback: LocalizedStringKey? = nil) -> String {
        if let bundle, bundle != .main {
            reportResource("String \(key.debugDescription): only strings in Bundle.main are available.")
        }
        let tables = StringTables.main
        if let entry = tables.tables[table ?? "Localizable"]?[key] {
            return tables.text(entry, (fallback ?? self).arguments)
        }
        let source = fallback ?? self
        return source.arguments.isEmpty ? source.key : tables.format(source.key, source.arguments)
    }

    /// What a view shows for this key: its text read as Markdown, with the values in it as they are.
    @MainActor func text(table: String? = nil, bundle: Bundle? = nil, fallback: LocalizedStringKey? = nil) -> Text {
        Markdown.text(marked.resolved(table: table, bundle: bundle, fallback: fallback?.marked))
    }

    private var marked: LocalizedStringKey {
        LocalizedStringKey(key: key, arguments: arguments.map { argument in
            switch argument {
            case .text(let value): .text("\(Markdown.open)\(value)\(Markdown.close)")
            case .key(let value): .text("\(Markdown.open)\(value.resolved())\(Markdown.close)")
            default: argument
            }
        })
    }

    private init(key: String, arguments: [Argument]) {
        self.key = key
        self.arguments = arguments
    }
}

public struct LocalizedStringResource: ExpressibleByStringInterpolation, Equatable, Sendable {
    public let key: String
    let value: LocalizedStringKey
    let table: String?

    public init(stringLiteral value: String) { self.init(value: LocalizedStringKey(value)) }
    public init(stringInterpolation: LocalizedStringKey.StringInterpolation) {
        self.init(value: LocalizedStringKey(stringInterpolation: stringInterpolation))
    }
    public init(_ key: StaticString, defaultValue: String.LocalizationValue, table: String? = nil,
                locale: Locale = .current, bundle: Bundle? = nil, comment: StaticString? = nil) {
        self.init(key: "\(key)", value: defaultValue, table: table)
    }

    private init(key: String? = nil, value: LocalizedStringKey, table: String? = nil) {
        self.key = key ?? value.key
        self.value = value
        self.table = table
    }

    var text: String { LocalizedStringKey(key).resolved(table: table, fallback: value) }
    @MainActor var shown: Text { LocalizedStringKey(key).text(table: table, fallback: value) }
}

extension String {
    public typealias LocalizationValue = LocalizedStringKey

    public init(localized value: LocalizationValue, table: String? = nil, bundle: Bundle? = nil,
                locale: Locale = .current, comment: StaticString? = nil) {
        self = value.resolved(table: table, bundle: bundle)
    }

    public init(localized key: StaticString, defaultValue: LocalizationValue, table: String? = nil,
                bundle: Bundle? = nil, locale: Locale = .current, comment: StaticString? = nil) {
        self = LocalizedStringKey("\(key)").resolved(table: table, bundle: bundle, fallback: defaultValue)
    }

    public init(localized resource: LocalizedStringResource) { self = resource.text }
}

/// Reads the inline Markdown of a string literal, as `Text` does on iOS. Lists, headings and other blocks stay as written.
private enum Markdown {
    /// Around a value that was put into the text. It is no Markdown, whatever is in it.
    static let open: Character = "\u{E000}", close: Character = "\u{E001}"

    struct Style: OptionSet {
        let rawValue: Int
        static let bold = Style(rawValue: 1), slanted = Style(rawValue: 2), code = Style(rawValue: 4)
        static let gone = Style(rawValue: 8), link = Style(rawValue: 16)
    }

    /// Characters in one style. `mark` is set while they may still open or close a style.
    struct Piece {
        var text: String
        var style: Style = []
        var mark: Character?
        var opens = false, closes = false
        var length = 0
    }

    @MainActor static func text(_ source: String) -> Text {
        guard source.contains(where: { "\\`&<[*_~\(open)".contains($0) }) else { return Text(verbatim: source) }
        var runs: [Piece] = []
        for piece in pieces(Array(source)[...]) where !piece.text.isEmpty {
            if let last = runs.last, last.style == piece.style { runs[runs.count - 1].text += piece.text } else { runs.append(piece) }
        }
        guard let first = runs.first else { return Text(verbatim: "") }
        return runs.dropFirst().reduce(styled(first)) { $0 + styled($1) }
    }

    @MainActor private static func styled(_ run: Piece) -> Text {
        var text = Text(verbatim: run.text)
        if run.style.contains(.bold) { text = text.bold() }
        if run.style.contains(.slanted) { text = text.italic() }
        if run.style.contains(.code) { text = text.monospaced() }
        if run.style.contains(.gone) { text = text.strikethrough() }
        if run.style.contains(.link) { text = text.foregroundColor(.accentColor) }
        return text
    }

    private static func pieces(_ source: ArraySlice<Character>) -> [Piece] {
        var result = [Piece(text: "")]
        var at = source.startIndex
        func add(_ text: String) {
            if result.last?.mark == nil, result.last?.style == [] { result[result.count - 1].text += text } else { result.append(Piece(text: text)) }
        }
        while at < source.endIndex {
            let character = source[at], rest = source[(at + 1)...]
            switch character {
            case open:
                let end = closing(rest)
                add(String(source[(at + 1)..<end].filter { $0 != open && $0 != close }))
                at = min(end + 1, source.endIndex)
            case "\\" where rest.first.map { $0.isASCII && ($0.isPunctuation || $0.isSymbol) } == true:
                add(String(rest.first!))
                at += 2
            case "`":
                let count = source[at...].prefix { $0 == "`" }.count
                if let end = codeEnd(source[(at + count)...], count) {
                    var code = source[(at + count)..<end].filter { $0 != open && $0 != close }.map { $0.isNewline ? " " : $0 }
                    if code.first == " ", code.last == " ", code.contains(where: { $0 != " " }) { code = Array(code.dropFirst().dropLast()) }
                    result.append(Piece(text: String(code), style: .code))
                    at = end + count
                } else {
                    add(String(repeating: "`", count: count))
                    at += count
                }
            case "&":
                if let (text, end) = entity(rest) { (at, _) = (end, add(text)) } else { (at, _) = (at + 1, add("&")) }
            case "<":
                if let end = rest.firstIndex(of: ">"), let colon = rest[..<end].firstIndex(of: ":"), colon - at > 2,
                   !rest[..<end].contains(where: { $0.isWhitespace || $0 == "<" }),
                   rest[..<colon].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+.-".contains($0)) }) {
                    result.append(Piece(text: String(rest[..<end]), style: .link))
                    at = end + 1
                } else { (at, _) = (at + 1, add("<")) }
            case "[":
                if let (label, end) = link(source, at) {
                    result += pieces(label).map { piece in
                        var piece = piece
                        piece.style.insert(.link)
                        piece.mark = nil
                        return piece
                    }
                    at = end
                } else { (at, _) = (at + 1, add("[")) }
            case "*", "_", "~":
                let count = source[at...].prefix { $0 == character }.count
                let before = at > source.startIndex ? source[at - 1] : " ", after = at + count < source.endIndex ? source[at + count] : " "
                func plain(_ character: Character) -> Bool { !character.isWhitespace && !character.isPunctuation && !character.isSymbol }
                let leads = !after.isWhitespace && (plain(after) || !plain(before))
                let trails = !before.isWhitespace && (plain(before) || !plain(after))
                var piece = Piece(text: String(repeating: character, count: count), mark: character, opens: leads, closes: trails, length: count)
                if character == "_" {
                    piece.opens = leads && (!trails || !plain(before))
                    piece.closes = trails && (!leads || !plain(after))
                }
                if character == "~", count > 2 { piece.mark = nil }
                result.append(piece)
                at += count
            default:
                add(String(character))
                at += 1
            }
        }
        match(&result)
        return result
    }

    /// Pairs the marks that open and close a style, by the rules of CommonMark.
    private static func match(_ pieces: inout [Piece]) {
        var end = 0
        while end < pieces.count {
            guard let mark = pieces[end].mark, pieces[end].closes, !pieces[end].text.isEmpty else { end += 1; continue }
            let start = pieces[..<end].lastIndex { piece in
                guard piece.mark == mark, piece.opens, !piece.text.isEmpty else { return false }
                if mark == "~" { return piece.text.count == pieces[end].text.count }
                let (first, last) = (piece.length, pieces[end].length)
                return !(piece.closes || pieces[end].opens) || (first + last) % 3 != 0 || first % 3 == 0 && last % 3 == 0
            }
            guard let start else { end += 1; continue }
            let used = mark == "~" ? pieces[end].text.count : min(pieces[start].text.count, pieces[end].text.count, 2)
            for index in (start + 1)..<end {
                pieces[index].style.insert(mark == "~" ? .gone : used == 2 ? .bold : .slanted)
                pieces[index].mark = nil
            }
            pieces[start].text.removeLast(used)
            pieces[end].text.removeLast(used)
        }
    }

    private static func closing(_ source: ArraySlice<Character>) -> Int {
        var depth = 1
        for index in source.indices {
            if source[index] == open { depth += 1 } else if source[index] == close { depth -= 1 }
            if depth == 0 { return index }
        }
        return source.endIndex
    }

    private static func codeEnd(_ source: ArraySlice<Character>, _ count: Int) -> Int? {
        var at = source.startIndex
        while let start = source[at...].firstIndex(of: "`") {
            let length = source[start...].prefix { $0 == "`" }.count
            if length == count { return start }
            at = start + length
        }
        return nil
    }

    /// The words of `[words](address)` that starts here, and where it ends.
    private static func link(_ source: ArraySlice<Character>, _ start: Int) -> (ArraySlice<Character>, Int)? {
        var at = start + 1, depth = 1
        while at < source.endIndex {
            switch source[at] {
            case "\\": at += 1
            case "[": depth += 1
            case "]": depth -= 1
            case open: at = closing(source[(at + 1)...])
            default: break
            }
            if depth == 0 { break }
            at += 1
        }
        guard at + 1 < source.endIndex, source[at + 1] == "(" else { return nil }
        let label = source[(start + 1)..<at]
        var end = at + 2
        depth = 1
        while end < source.endIndex {
            if source[end] == "\\" { end += 1 } else if source[end] == "(" { depth += 1 } else if source[end] == ")" { depth -= 1 }
            if depth == 0 { break }
            end += 1
        }
        guard end < source.endIndex else { return nil }
        // After a space there can only be a title in quotes.
        let address = String(source[(at + 2)..<end].filter { $0 != open && $0 != close }).trimmingCharacters(in: .whitespacesAndNewlines)
        if let space = address.firstIndex(where: \.isWhitespace), !address.hasPrefix("<") {
            guard let quote = address[space...].first(where: { !$0.isWhitespace }), "\"'(".contains(quote) else { return nil }
        }
        return (label, end + 1)
    }

    private static func entity(_ source: ArraySlice<Character>) -> (String, Int)? {
        guard let end = source.prefix(32).firstIndex(of: ";") else { return nil }
        let name = String(source[..<end])
        guard name.hasPrefix("#") else { return names[name].map { (String($0), end + 1) } }
        let digits = name.dropFirst()
        let code = digits.lowercased().hasPrefix("x") ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
        guard let code else { return nil }
        return (String(Character(code == 0 ? "\u{FFFD}" : Unicode.Scalar(code) ?? "\u{FFFD}")), end + 1)
    }

    /// The names of HTML 4 that text uses, instead of all 2,125 of HTML 5. Another name stays as written.
    private static let names: [String: Character] = {
        let latin = """
        nbsp iexcl cent pound curren yen brvbar sect uml copy ordf laquo not shy reg macr deg plusmn sup2 sup3 acute \
        micro para middot cedil sup1 ordm raquo frac14 frac12 frac34 iquest Agrave Aacute Acirc Atilde Auml Aring AElig \
        Ccedil Egrave Eacute Ecirc Euml Igrave Iacute Icirc Iuml ETH Ntilde Ograve Oacute Ocirc Otilde Ouml times Oslash \
        Ugrave Uacute Ucirc Uuml Yacute THORN szlig agrave aacute acirc atilde auml aring aelig ccedil egrave eacute \
        ecirc euml igrave iacute icirc iuml eth ntilde ograve oacute ocirc otilde ouml divide oslash ugrave uacute ucirc \
        uuml yacute thorn yuml
        """.split(separator: " ")
        let others = """
        quot 22 amp 26 lt 3C gt 3E apos 27 ndash 2013 mdash 2014 lsquo 2018 rsquo 2019 sbquo 201A ldquo 201C rdquo 201D \
        bdquo 201E bull 2022 hellip 2026 prime 2032 Prime 2033 lsaquo 2039 rsaquo 203A euro 20AC trade 2122 larr 2190 \
        uarr 2191 rarr 2192 darr 2193 harr 2194 infin 221E ne 2260 le 2264 ge 2265 asymp 2248 equiv 2261 minus 2212 \
        radic 221A sum 2211 prod 220F part 2202 int 222B spades 2660 clubs 2663 hearts 2665 diams 2666 check 2713 cross \
        2717 star 2606 starf 2605 ensp 2002 emsp 2003 thinsp 2009 zwj 200D zwnj 200C OElig 152 oelig 153 Scaron 160 \
        scaron 161 Yuml 178 fnof 192 alpha 3B1 beta 3B2 gamma 3B3 delta 3B4 epsilon 3B5 zeta 3B6 eta 3B7 theta 3B8 iota \
        3B9 kappa 3BA lambda 3BB mu 3BC nu 3BD xi 3BE omicron 3BF pi 3C0 rho 3C1 sigma 3C3 tau 3C4 upsilon 3C5 phi 3C6 \
        chi 3C7 psi 3C8 omega 3C9 Gamma 393 Delta 394 Theta 398 Lambda 39B Xi 39E Pi 3A0 Sigma 3A3 Phi 3A6 Psi 3A8 Omega \
        3A9 dagger 2020 Dagger 2021 permil 2030
        """.split(separator: " ")
        var names: [String: Character] = [:]
        for (index, name) in latin.enumerated() { names[String(name)] = Character(Unicode.Scalar(UInt8(160 + index))) }
        for index in stride(from: 0, to: others.count, by: 2) {
            names[String(others[index])] = UInt32(others[index + 1], radix: 16).flatMap(Unicode.Scalar.init).map(Character.init)
        }
        return names
    }()
}

struct StringTables: Decodable, Sendable {
    enum Entry: Decodable, Sendable {
        case plain(String)
        case varied(Variation)

        init(from decoder: any Decoder) throws {
            let value = try decoder.singleValueContainer()
            if let text = try? value.decode(String.self) { self = .plain(text) }
            else { self = .varied(try value.decode(Variation.self)) }
        }
    }

    struct Variation: Decodable, Sendable {
        struct Count: Decodable, Sendable {
            let argument: Int?
            let specifier: String
            let forms: [String: String]
        }

        let plural: [String: String]?
        let format: String?
        let counts: [String: Count]?
    }

    var language = "en"
    var tables: [String: [String: Entry]] = [:]
    var locale: Locale { Locale(identifier: language) }

    static let main: StringTables = {
        guard let url = Bundle.main.url(forResource: "vphone-strings", withExtension: "json") else { return StringTables() }
        do { return try JSONDecoder().decode(StringTables.self, from: Data(contentsOf: url)) }
        catch {
            reportResource("Cannot read the app's strings: \(error)")
            return StringTables()
        }
    }()

    func text(_ entry: Entry, _ arguments: [LocalizedStringKey.Argument]) -> String {
        switch entry {
        case .plain(let text): return arguments.isEmpty ? text : format(text, arguments)
        case .varied(let variation):
            if let forms = variation.plural { return format(form(forms, for: arguments.lazy.compactMap(\.number).first), arguments) }
            return format(variation.format ?? "", arguments, variation.counts ?? [:])
        }
    }

    private func form(_ forms: [String: String], for number: Double?) -> String {
        guard let number else { return forms["other"] ?? "" }
        if number == 0, let zero = forms["zero"] { return zero }
        return forms[pluralCategory(number, language: language)] ?? forms["other"] ?? ""
    }

    func format(_ text: String, _ arguments: [LocalizedStringKey.Argument], _ counts: [String: Variation.Count] = [:]) -> String {
        let specifier = #/%(?:(?<percent>%)|(?:(?<index>[1-9])\$)?(?:\#@(?<count>\w+)@|(?<flags>[-+ 0#]*[0-9]*(?:\.[0-9]+)?)(?:hh|h|ll|l|q|z|t|j)?(?<kind>[@dDiuUxXofFeEgGs])))/#
        var result = ""
        var rest = text[...]
        var next = 0
        while let match = rest.firstMatch(of: specifier) {
            result += rest[..<match.range.lowerBound]
            rest = rest[match.range.upperBound...]
            if match.percent != nil {
                result += "%"
                continue
            }
            let count = match.count.flatMap { counts[String($0)] }
            let position = match.index.flatMap { Int($0) } ?? count?.argument
            let index = position.map { $0 - 1 } ?? next
            if position == nil { next += 1 }
            guard arguments.indices.contains(index) else {
                result += match.output.0
                continue
            }
            let argument = arguments[index]
            if let count {
                let form = form(count.forms, for: argument.number)
                    .replacingOccurrences(of: "%arg", with: "%" + count.specifier)
                result += format(form, [argument])
            } else {
                result += argument.text(flags: match.flags.map(String.init) ?? "", kind: match.kind ?? "@", self)
            }
        }
        return result + rest
    }
}

private extension LocalizedStringKey.Argument {
    var number: Double? {
        switch self {
        case .integer(let value): Double(value)
        case .unsigned(let value): Double(value)
        case .real(let value): value
        case .text, .key: nil
        }
    }

    func text(flags: String, kind: Substring, _ tables: StringTables) -> String {
        let locale = tables.locale
        switch self {
        case .text(let value): return value
        case .key(let key): return key.resolved()
        case .integer(let value):
            if flags.isEmpty, "@dDiuU".contains(kind) { return value.formatted(.number.locale(locale)) }
            if "@fFeEgG".contains(kind) { return String(format: "%\(flags)f", locale: locale, Double(value)) }
            return String(format: "%\(flags)ll\(kind)", locale: locale, value)
        case .unsigned(let value):
            if flags.isEmpty, "@dDiuU".contains(kind) { return value.formatted(.number.locale(locale)) }
            return String(format: "%\(flags)llu", locale: locale, value)
        case .real(let value):
            return String(format: "%\(flags)\("fFeEgG".contains(kind) ? kind : "f")", locale: locale, value)
        }
    }
}

/// The CLDR cardinal categories for whole numbers in common languages. Other languages use one and other.
private func pluralCategory(_ value: Double, language: String) -> String {
    let code = language.prefix { $0 != "-" && $0 != "_" }.lowercased()
    guard value == value.rounded(), abs(value) < 1e15 else {
        return ["fr", "pt"].contains(code) && abs(value) < 2 ? "one" : "other"
    }
    let n = Int(abs(value)), last = n % 10, pair = n % 100
    let teen = (11...14).contains(pair), few = (2...4).contains(last) && !teen
    switch code {
    case "ja", "zh", "ko", "th", "vi", "id", "ms", "yue", "my", "lo": return "other"
    case "fr", "pt", "hy": return n < 2 ? "one" : "other"
    case "hi", "bn", "fa", "gu", "kn", "am", "zu": return n < 2 ? "one" : "other"
    case "ru", "uk", "be": return last == 1 && pair != 11 ? "one" : few ? "few" : "many"
    case "sr", "hr", "bs": return last == 1 && pair != 11 ? "one" : few ? "few" : "other"
    case "pl": return n == 1 ? "one" : few ? "few" : "many"
    case "cs", "sk": return n == 1 ? "one" : (2...4).contains(n) ? "few" : "other"
    case "sl": return pair == 1 ? "one" : pair == 2 ? "two" : (3...4).contains(pair) ? "few" : "other"
    case "ro": return n == 1 ? "one" : n == 0 || (1...19).contains(pair) ? "few" : "other"
    case "lt": return teen || (15...19).contains(pair) || last == 0 ? "other" : last == 1 ? "one" : "few"
    case "lv": return last == 0 || (11...19).contains(pair) ? "zero" : last == 1 ? "one" : "other"
    case "he", "iw": return n == 1 ? "one" : n == 2 ? "two" : "other"
    case "ar":
        return n < 3 ? ["zero", "one", "two"][n] : (3...10).contains(pair) ? "few" : pair >= 11 ? "many" : "other"
    default: return n == 1 ? "one" : "other"
    }
}

extension Text {
    public init(_ key: LocalizedStringKey, tableName: String? = nil, bundle: Bundle? = nil, comment: StaticString? = nil) {
        self = key.text(table: tableName, bundle: bundle)
    }
    public init(_ resource: LocalizedStringResource) { self = resource.shown }
}

extension Button {
    public init(_ key: LocalizedStringKey, action: @escaping () -> Void) { self.init(action: action) { key.text() } }
}

extension Button {
    public init(_ key: LocalizedStringKey, role: ButtonRole?, action: @escaping () -> Void) {
        self.init(role: role, action: action) { key.text() }
    }
    public init(_ key: LocalizedStringKey, systemImage: String, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.init(role: role, action: action) { Label(key, systemImage: systemImage) }
    }
}

extension Label {
    public init(_ key: LocalizedStringKey, systemImage: String) { self.init { key.text() } icon: { Image(systemName: systemImage) } }
}

extension Toggle {
    public init(_ key: LocalizedStringKey, isOn: Binding<Bool>) { self.init(isOn: isOn) { key.text() } }
}

extension TextField {
    public init(_ key: LocalizedStringKey, text: Binding<String>) { self.init(text: text) { key.text() } }
    public init(_ key: LocalizedStringKey, value: Binding<Double>, format: FloatingPointFormatStyle<Double>.Currency) {
        self.init(key.text().plain, value: value, format: format)
    }
}

extension NavigationLink {
    public init(_ key: LocalizedStringKey, @ViewBuilder destination: @escaping () -> Group) {
        self.init(destination: destination) { key.text() }
    }
    public init(_ key: LocalizedStringKey, destination: some View) { self.init(destination: destination) { key.text() } }
}

extension Section {
    public init(_ key: LocalizedStringKey, @ViewBuilder content: () -> Group) { self.init(key.text(), content: content) }
}

extension Picker {
    public init(_ key: LocalizedStringKey, selection: Binding<Selection>, content: () -> ForEach) {
        self.init(key.text().plain, selection: selection, content: content)
    }
}

extension View {
    public func navigationTitle(_ key: LocalizedStringKey) -> some View { navigationTitle(key.text()) }
    public func navigationBarTitle(_ key: LocalizedStringKey) -> some View { navigationBarTitle(key.text()) }
    public func accessibilityLabel(_ key: LocalizedStringKey) -> some View { accessibilityLabel(key.text()) }
}

extension ProgressView {
    public init(_ key: LocalizedStringKey) { self.init { key.text() } }
    public init<V: BinaryFloatingPoint>(_ key: LocalizedStringKey, value: V?, total: V = 1.0) {
        self.init(value: value, total: total) { key.text() }
    }
}

extension View {
    public func alert(
        _ key: LocalizedStringKey, isPresented: Binding<Bool>, @ViewBuilder actions: @escaping () -> Group
    ) -> some View {
        alert(key.text(), isPresented: isPresented, actions: actions)
    }
    public func alert(
        _ key: LocalizedStringKey, isPresented: Binding<Bool>, @ViewBuilder actions: @escaping () -> Group,
        @ViewBuilder message: @escaping () -> Group
    ) -> some View {
        alert(key.text(), isPresented: isPresented, actions: actions, message: message)
    }
    public func alert<Value>(
        _ key: LocalizedStringKey, isPresented: Binding<Bool>, presenting data: Value?,
        @ViewBuilder actions: @escaping (Value) -> Group
    ) -> some View {
        alert(key.text(), isPresented: isPresented, presenting: data, actions: actions)
    }
    public func alert<Value>(
        _ key: LocalizedStringKey, isPresented: Binding<Bool>, presenting data: Value?,
        @ViewBuilder actions: @escaping (Value) -> Group,
        @ViewBuilder message: @escaping (Value) -> Group
    ) -> some View {
        alert(key.text(), isPresented: isPresented, presenting: data, actions: actions, message: message)
    }
    public func confirmationDialog(
        _ key: LocalizedStringKey, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, @ViewBuilder actions: @escaping () -> Group
    ) -> some View {
        confirmationDialog(key.text(), isPresented: isPresented, titleVisibility: titleVisibility, actions: actions)
    }
    public func confirmationDialog(
        _ key: LocalizedStringKey, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, @ViewBuilder actions: @escaping () -> Group,
        @ViewBuilder message: @escaping () -> Group
    ) -> some View {
        confirmationDialog(key.text(), isPresented: isPresented, titleVisibility: titleVisibility, actions: actions, message: message)
    }
    public func confirmationDialog<Value>(
        _ key: LocalizedStringKey, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, presenting data: Value?,
        @ViewBuilder actions: @escaping (Value) -> Group
    ) -> some View {
        confirmationDialog(key.text(), isPresented: isPresented, titleVisibility: titleVisibility, presenting: data, actions: actions)
    }
    public func confirmationDialog<Value>(
        _ key: LocalizedStringKey, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, presenting data: Value?,
        @ViewBuilder actions: @escaping (Value) -> Group,
        @ViewBuilder message: @escaping (Value) -> Group
    ) -> some View {
        confirmationDialog(key.text(), isPresented: isPresented, titleVisibility: titleVisibility, presenting: data, actions: actions, message: message)
    }
}
