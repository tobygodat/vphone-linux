@_exported import Foundation
@_spi(Resources) import SwiftUI

private func reportResource(_ problem: String) {
    if Thread.isMainThread { MainActor.assumeIsolated { rejectResource(problem) } }
    else { Task { @MainActor in rejectResource(problem) } }
}

public struct LocalizedStringKey: ExpressibleByStringInterpolation, Equatable, Sendable {
    final class StyledValue: Equatable, Sendable {
        let render: @Sendable (Locale) -> String
        init(_ render: @escaping @Sendable (Locale) -> String) { self.render = render }
        static func == (lhs: StyledValue, rhs: StyledValue) -> Bool { lhs === rhs }
    }

    enum Argument: Equatable, Sendable {
        case text(String)
        case formatted(StyledValue)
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

        private mutating func appendNumber(_ argument: Argument, _ specifier: String?, or fallback: String) {
            guard let specifier else { return append(argument, fallback) }
            if specifier.hasPrefix("%'") { return appendLiteral(String(specifier.dropFirst())) }
            let integer = if case .real = argument { false } else { true }
            append(argument, NumberSpecifier(specifier, integer: integer) == nil ? fallback : specifier)
        }

        public mutating func appendInterpolation(_ value: String) { append(.text(value), "%@") }
        public mutating func appendInterpolation(_ value: LocalizedStringKey) { append(.key(value), "%@") }
        @_disfavoredOverload public mutating func appendInterpolation<T>(_ value: T) { append(.text(String(describing: value)), "%@") }
        public mutating func appendInterpolation<T: SignedInteger & FixedWidthInteger>(_ value: T, specifier: String? = nil) {
            guard let number = Int64(exactly: value) else { return appendLiteral(String(value)) }
            appendNumber(.integer(number), specifier, or: T.bitWidth > 32 ? "%lld" : "%d")
        }
        public mutating func appendInterpolation<T: UnsignedInteger & FixedWidthInteger>(_ value: T, specifier: String? = nil) {
            guard let number = UInt64(exactly: value) else { return appendLiteral(String(value)) }
            appendNumber(.unsigned(number), specifier, or: T.bitWidth > 32 ? "%llu" : "%u")
        }
        public mutating func appendInterpolation<T: BinaryFloatingPoint>(_ value: T, specifier: String = "%lf") {
            appendNumber(.real(Double(value)), specifier, or: "%lf")
        }
        public mutating func appendInterpolation<F: FormatStyle & Sendable>(_ value: F.FormatInput, format: F)
            where F.FormatInput: Sendable, F.FormatOutput == String {
            append(.formatted(StyledValue { format.locale($0).format(value) }), "%@")
        }
        @_disfavoredOverload public mutating func appendInterpolation<F: FormatStyle>(_ value: F.FormatInput, format: F) where F.FormatOutput == String {
            append(.text(format.locale(StringTables.main.locale).format(value)), "%@")
        }
    }

    func resolved(table: String? = nil, bundle: Bundle? = nil, fallback: LocalizedStringKey? = nil, locale: Locale? = nil) -> String {
        let found = StringTables.of(bundle)
        if found == nil {
            reportResource("String \(key.debugDescription): only strings in Bundle.main and Bundle.module are available.")
        }
        var tables = found ?? .main
        if let locale { tables.language = locale.identifier }
        if let entry = tables.tables[table ?? "Localizable"]?[key] {
            return tables.text(entry, (fallback ?? self).arguments)
        }
        let source = fallback ?? self
        return source.arguments.isEmpty ? source.key : tables.format(source.key, source.arguments)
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

    /// The host has the texts of one language only.
    public var locale: Locale {
        get { .current }
        set { if newValue != .current { DispatchQueue.main.async { SideEffects.ignore("LocalizedStringResource.locale") } } }
    }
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

    static let main = read(.main) ?? StringTables()
    private static let lock = NSLock()
    nonisolated(unsafe) private static var others: [String: StringTables?] = [:]

    /// The strings of the app or of a package. Nil for a bundle whose strings were not prepared.
    static func of(_ bundle: Bundle?) -> StringTables? {
        guard let bundle, bundle != .main else { return main }
        return lock.withLock {
            if let known = others[bundle.bundlePath] { return known }
            let found = read(bundle)
            others[bundle.bundlePath] = .some(found)
            return found
        }
    }

    private static func read(_ bundle: Bundle) -> StringTables? {
        guard let url = bundle.url(forResource: "vphone-strings", withExtension: "json") else { return nil }
        do { return try JSONDecoder().decode(StringTables.self, from: Data(contentsOf: url)) }
        catch {
            reportResource("Cannot read the app's strings: \(error)")
            return StringTables()
        }
    }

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
        let specifier = #/%(?:(?<percent>%)|(?:(?<index>[1-9])\$)?(?:\#@(?<count>\w+)@|(?<flags>[-+ 0#]{0,8}[0-9]{0,3}(?:\.[0-9]{1,3})?)(?:hh|h|ll|l|q|z|t|j)?(?<kind>[@dDiuUxXofFeEgGs])))/#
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
        case .text, .formatted, .key: nil
        }
    }

    func text(flags: String, kind: Substring, _ tables: StringTables) -> String {
        let locale = tables.locale
        switch self {
        case .text(let value): return value
        case .formatted(let value): return value.render(locale)
        case .key(let key): return key.resolved(locale: locale)
        case .integer(let value):
            if flags.isEmpty, "@dDiuU".contains(kind) { return value.formatted(.number.locale(locale)) }
            if "@fFeEgG".contains(kind) { return String(format: "%\(flags)f", locale: locale, Double(value)) }
            return String(format: "%\(flags)ll\("diuoxX".contains(kind) ? kind : "d")", locale: locale, value)
        case .unsigned(let value):
            if flags.isEmpty, "@dDiuU".contains(kind) { return value.formatted(.number.locale(locale)) }
            return String(format: "%\(flags)llu", locale: locale, value)
        case .real(let value):
            if "@fF".contains(kind), let places = flags.isEmpty ? 6 : flags.first == "." ? Int(flags.dropFirst()) : nil, places <= 128 {
                return value.formatted(.number.precision(.fractionLength(places)).locale(locale))
            }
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
