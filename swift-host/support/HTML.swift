import Foundation

/// Reads HTML as recorded on iOS 27.2: the text, its line breaks and its links. Fonts and colors are left out.
extension NSAttributedString {
    public struct DocumentType: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let plain = Self(rawValue: "NSPlainText")
        public static let html = Self(rawValue: "NSHTML")
        public static let rtf = Self(rawValue: "NSRTF")
    }
    public struct DocumentReadingOptionKey: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let documentType = Self(rawValue: "DocumentType")
        public static let characterEncoding = Self(rawValue: "CharacterEncoding")
        public static let defaultAttributes = Self(rawValue: "DefaultAttributes")
    }

    public convenience init(
        data: Data, options: [DocumentReadingOptionKey: Any] = [:], documentAttributes: UnsafeMutablePointer<NSDictionary?>?
    ) throws {
        let encoding = (options[.characterEncoding] as? UInt).map { String.Encoding(rawValue: $0) } ?? .utf8
        guard let text = String(data: data, encoding: encoding) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
        switch options[.documentType] as? DocumentType ?? .plain {
        case .html: self.init(attributedString: HTMLText(text).result)
        case .plain: self.init(string: text)
        default: throw CocoaError(.fileReadUnknown)
        }
    }
}

extension NSAttributedString.Key {
    public static let link = Self("NSLink")
}

extension AttributedString {
    /// Only links carry over.
    public init(_ text: NSAttributedString) {
        self.init()
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length), options: []) { attributes, range, _ in
            var part = AttributedString(text.attributedSubstring(from: range).string)
            part.link = attributes[.link] as? URL ?? (attributes[.link] as? String).flatMap { URL(string: $0) }
            append(part)
        }
    }
    public init<Scope: AttributeScope>(_ text: NSAttributedString, including scope: KeyPath<AttributeScopes, Scope.Type>) throws { self.init(text) }
    public init<Scope: AttributeScope>(_ text: NSAttributedString, including scope: Scope.Type) throws { self.init(text) }
}

private struct HTMLText {
    private static let blocks: Set<String> = [
        "p", "div", "ul", "ol", "li", "dl", "dt", "dd", "h1", "h2", "h3", "h4", "h5", "h6", "pre", "blockquote", "table", "tr", "hr",
        "section", "article", "header", "footer", "main", "nav", "form", "body",
    ]
    private static let hidden: Set<String> = ["script", "style", "title"]
    private static let entities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}", "copy": "©", "reg": "®", "trade": "™", "hellip": "…",
        "mdash": "—", "ndash": "–", "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "laquo": "«", "raquo": "»", "bull": "•", "middot": "·",
        "euro": "€", "pound": "£", "yen": "¥", "cent": "¢", "sect": "§", "deg": "°", "times": "×", "divide": "÷", "plusmn": "±",
        "auml": "ä", "ouml": "ö", "uuml": "ü", "Auml": "Ä", "Ouml": "Ö", "Uuml": "Ü", "szlig": "ß", "agrave": "à", "aacute": "á", "acirc": "â",
        "ccedil": "ç", "egrave": "è", "eacute": "é", "ecirc": "ê", "euml": "ë", "iacute": "í", "icirc": "î", "iuml": "ï", "ntilde": "ñ",
        "oacute": "ó", "ocirc": "ô", "ugrave": "ù", "uacute": "ú", "ucirc": "û",
    ]

    let result = NSMutableAttributedString(string: "")
    private var link: URL?
    private var isPre = false, startsPre = false
    private var needsSpace = false, isLineStart = true
    /// The link that a space belongs to if more text follows it.
    private var linkOfSpace: URL?
    /// Whether a paragraph is open, and whether anything is in it. An empty one is a line of its own.
    private var inParagraph = false, isEmpty = true

    init(_ html: String) {
        var rest = html.replacingOccurrences(of: "\r\n", with: "\n")[...]
        while let first = rest.first {
            if rest.hasPrefix("<!--") {
                rest = rest.range(of: "-->").map { rest[$0.upperBound...] } ?? ""
            } else if first == "<", let next = rest.dropFirst().first, next.isASCII && next.isLetter || "/!?".contains(next) {
                let end = Self.end(of: rest)
                let tag = rest[..<end].dropFirst()
                rest = rest[end...].dropFirst()
                if let name = apply(tag), Self.hidden.contains(name) {
                    rest = rest.range(of: "</\(name)", options: .caseInsensitive).map { rest[$0.lowerBound...] } ?? ""
                }
            } else {
                let end = rest.dropFirst().firstIndex(of: "<") ?? rest.endIndex
                write(Self.decoded(rest[..<end]))
                rest = rest[end...]
            }
        }
        closeParagraph()
    }

    /// Where a tag's `>` is. One in quotes doesn't count.
    private static func end(of text: Substring) -> String.Index {
        var quote: Character?
        for index in text.indices {
            let character = text[index]
            if let open = quote { if character == open { quote = nil } }
            else if character == ">" { return index }
            else if character == "\"" || character == "'" { quote = character }
        }
        return text.endIndex
    }

    /// The name of a tag that opens.
    private mutating func apply(_ tag: Substring) -> String? {
        let closes = tag.first == "/"
        let name = tag.drop { $0 == "/" }.prefix { $0.isLetter || $0.isNumber }.lowercased()
        switch name {
        case "br": breakLine()
        case "a": link = closes ? nil : Self.value("href", in: tag).flatMap { URL(string: $0) }
        case "p" where closes: closeParagraph()
        case _ where Self.blocks.contains(name):
            closeParagraph()
            if !isLineStart { breakLine() }
            if name == "pre" { (isPre, startsPre) = (!closes, !closes) }
            if name == "p" { (inParagraph, isEmpty) = (true, true) }
        default: break
        }
        return closes ? nil : name
    }

    private mutating func closeParagraph() {
        if inParagraph && (isEmpty || !isLineStart) { breakLine() }
        inParagraph = false
    }

    private mutating func breakLine() {
        append("\n")
        (needsSpace, isLineStart) = (false, true)
    }

    private mutating func write(_ text: String) {
        var text = text[...]
        if isPre {
            if startsPre, text.first == "\n" { text = text.dropFirst() }
            startsPre = false
            append(String(text))
            if let last = text.last { (isLineStart, isEmpty) = (last == "\n", false) }
            return
        }
        if needsSpace, let first = text.first, !" \n\t".contains(first) {
            append(" ", linkOfSpace)
            needsSpace = false
        }
        var shown = ""
        for character in text {
            if character == " " || character == "\n" || character == "\t" {
                (needsSpace, linkOfSpace) = (!isLineStart, needsSpace ? linkOfSpace : link)
            } else {
                if needsSpace { shown.append(" ") }
                shown.append(character)
                (needsSpace, isLineStart, isEmpty) = (false, false, false)
            }
        }
        append(shown)
    }

    private func append(_ text: String) { append(text, link) }
    private func append(_ text: String, _ link: URL?) {
        if !text.isEmpty { result.append(NSAttributedString(string: text, attributes: link.map { [.link: $0] } ?? [:])) }
    }

    private static func value(_ name: String, in tag: Substring) -> String? {
        guard let found = tag.range(of: "\\b\(name)\\s*=\\s*(\"[^\"]*\"|'[^']*'|[^\\s>]+)", options: [.regularExpression, .caseInsensitive]),
              let equals = tag[found].firstIndex(of: "=") else { return nil }
        let value = tag[found][equals...].dropFirst().drop { $0.isWhitespace }
        return decoded(value.first == "\"" || value.first == "'" ? value.dropFirst().dropLast() : value)
    }

    private static func decoded(_ text: Substring) -> String {
        var (rest, result) = (text, "")
        while let start = rest.firstIndex(of: "&") {
            result += rest[..<start]
            rest = rest[start...].dropFirst()
            guard let end = rest.prefix(10).firstIndex(of: ";"), let character = character(rest[..<end]) else { result += "&"; continue }
            result += character
            rest = rest[end...].dropFirst()
        }
        return result + rest
    }

    private static func character(_ name: Substring) -> String? {
        guard name.first == "#" else { return entities[String(name)] }
        let digits = name.dropFirst(), isHex = digits.first == "x" || digits.first == "X"
        return UInt32(isHex ? digits.dropFirst() : digits, radix: isHex ? 16 : 10).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
    }
}
