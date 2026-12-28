import Foundation
@_spi(Resources) import SwiftUI

// Markdown in string literals and tables. In a file of its own, because the web engine copies Strings.swift.

extension LocalizedStringKey {
    /// What a view shows for this key: its text read as Markdown, with the values in it as they are.
    @MainActor func text(table: String? = nil, bundle: Bundle? = nil, fallback: LocalizedStringKey? = nil) -> Text {
        if arguments.isEmpty && fallback == nil { return Markdown.text(resolved(table: table, bundle: bundle)) }
        return Text(localized: { locale in
            Markdown.text(marked(locale).resolved(table: table, bundle: bundle, fallback: fallback?.marked(locale), locale: locale))
        })
    }

    private func marked(_ locale: Locale?) -> LocalizedStringKey {
        LocalizedStringKey(key: key, arguments: arguments.map { argument in
            switch argument {
            case .text(let value): .text("\(Markdown.open)\(value)\(Markdown.close)")
            case .formatted(let value): .text("\(Markdown.open)\(value.render(locale ?? StringTables.main.locale))\(Markdown.close)")
            case .key(let value): .text("\(Markdown.open)\(value.resolved(locale: locale))\(Markdown.close)")
            default: argument
            }
        })
    }

    private init(key: String, arguments: [Argument]) {
        self.key = key
        self.arguments = arguments
    }
}

/// Reads the inline Markdown of a string literal, as `Text` does on iOS. Lists, headings and other blocks stay as written.
enum Markdown {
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
        /// The address of a link.
        var link: String?
    }

    @MainActor static func text(_ source: String) -> Text {
        guard source.contains(where: { "\\`&<[*_~\(open)".contains($0) }) else { return Text(verbatim: source) }
        let runs = runs(source)
        guard let first = runs.first else { return Text(verbatim: "") }
        return runs.dropFirst().reduce(styled(first)) { $0 + styled($1) }
    }

    /// The text without its marks, in parts of one style each.
    static func runs(_ source: String) -> [Piece] {
        var runs: [Piece] = []
        for piece in pieces(Array(source)[...]) where !piece.text.isEmpty {
            if let last = runs.last, last.style == piece.style, last.link == piece.link { runs[runs.count - 1].text += piece.text } else { runs.append(piece) }
        }
        return runs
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
                    result.append(Piece(text: String(rest[..<end]), style: .link, link: String(rest[..<end])))
                    at = end + 1
                } else { (at, _) = (at + 1, add("<")) }
            case "[":
                if let (label, address, end) = link(source, at) {
                    result += pieces(label).map { piece in
                        var piece = piece
                        piece.style.insert(.link)
                        piece.link = address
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

    /// The words and address of `[words](address)` that starts here, and where it ends.
    private static func link(_ source: ArraySlice<Character>, _ start: Int) -> (words: ArraySlice<Character>, address: String, end: Int)? {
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
            return (label, String(address[..<space]), end + 1)
        }
        return (label, address.trimmingCharacters(in: CharacterSet(charactersIn: "<>")), end + 1)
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
