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
    public init<Format: ParseableFormatStyle>(_ key: LocalizedStringKey, value: Binding<Format.FormatInput>, format: Format, prompt: Text? = nil)
    where Format.FormatOutput == String {
        self.init(key.text().plain, value: value, format: format, prompt: prompt)
    }
    public init<Format: ParseableFormatStyle>(_ key: LocalizedStringKey, value: Binding<Format.FormatInput?>, format: Format, prompt: Text? = nil)
    where Format.FormatOutput == String {
        self.init(key.text().plain, value: value, format: format, prompt: prompt)
    }
    public init(
        _ key: LocalizedStringKey, text: Binding<String>, onEditingChanged: @escaping (Bool) -> Void, onCommit: @escaping () -> Void
    ) {
        self.init(key.text().plain, text: text, onEditingChanged: onEditingChanged, onCommit: onCommit)
    }
    public init(_ key: LocalizedStringKey, text: Binding<String>, onEditingChanged: @escaping (Bool) -> Void) {
        self.init(key.text().plain, text: text, onEditingChanged: onEditingChanged)
    }
    public init(_ key: LocalizedStringKey, text: Binding<String>, onCommit: @escaping () -> Void) {
        self.init(key.text().plain, text: text, onCommit: onCommit)
    }
    public init<Value>(
        _ key: LocalizedStringKey, value: Binding<Value>, formatter: Formatter,
        onEditingChanged: @escaping (Bool) -> Void = { _ in }, onCommit: @escaping () -> Void = {}
    ) {
        self.init(key.text().plain, value: value, formatter: formatter, onEditingChanged: onEditingChanged, onCommit: onCommit)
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
    public init(_ key: LocalizedStringKey, selection: Binding<Selection>, @ViewBuilder content: () -> Group) {
        self.init(key.text().plain, selection: selection, content: content)
    }
}

extension View {
    public func navigationTitle(_ key: LocalizedStringKey) -> some View { navigationTitle(key.text()) }
    public func navigationBarTitle(_ key: LocalizedStringKey) -> some View { navigationBarTitle(key.text()) }
    public func navigationBarTitle(_ key: LocalizedStringKey, displayMode: NavigationBarItem.TitleDisplayMode) -> some View {
        navigationBarTitle(key.text(), displayMode: displayMode)
    }
    public func badge(_ key: LocalizedStringKey?) -> some View { badge(key.map { $0.text() }) }
    public func accessibilityLabel(_ key: LocalizedStringKey) -> some View { accessibilityLabel(key.text()) }
    public func accessibilityHint(_ key: LocalizedStringKey) -> some View { self }
    public func accessibilityValue(_ key: LocalizedStringKey) -> some View { accessibilityValue(key.text()) }
    public func accessibilityAction(named key: LocalizedStringKey, _ handler: @escaping () -> Void) -> some View { self }
    public func help(_ key: LocalizedStringKey) -> some View { self }
}

extension ProgressView {
    public init(_ key: LocalizedStringKey) { self.init { key.text() } }
    public init<V: BinaryFloatingPoint>(_ key: LocalizedStringKey, value: V?, total: V = 1.0) {
        self.init(value: value, total: total) { key.text() }
    }
}

extension Stepper {
    public init(
        _ key: LocalizedStringKey, onIncrement: (() -> Void)?, onDecrement: (() -> Void)?, onEditingChanged: @escaping (Bool) -> Void = { _ in }
    ) { self.init(label: { key.text() }, onIncrement: onIncrement, onDecrement: onDecrement, onEditingChanged: onEditingChanged) }
    public init<V: Strideable>(
        _ key: LocalizedStringKey, value: Binding<V>, step: V.Stride = 1, onEditingChanged: @escaping (Bool) -> Void = { _ in }
    ) { self.init(value: value, step: step, label: { key.text() }, onEditingChanged: onEditingChanged) }
    public init<V: Strideable>(
        _ key: LocalizedStringKey, value: Binding<V>, in bounds: ClosedRange<V>, step: V.Stride = 1, onEditingChanged: @escaping (Bool) -> Void = { _ in }
    ) { self.init(value: value, in: bounds, step: step, label: { key.text() }, onEditingChanged: onEditingChanged) }
}

extension DatePicker {
    public init(_ key: LocalizedStringKey, selection: Binding<Date>, displayedComponents: Components = [.hourAndMinute, .date]) {
        self.init(selection: selection, displayedComponents: displayedComponents) { key.text() }
    }
    public init(_ key: LocalizedStringKey, selection: Binding<Date>, in range: ClosedRange<Date>, displayedComponents: Components = [.hourAndMinute, .date]) {
        self.init(selection: selection, in: range, displayedComponents: displayedComponents) { key.text() }
    }
    public init(_ key: LocalizedStringKey, selection: Binding<Date>, in range: PartialRangeFrom<Date>, displayedComponents: Components = [.hourAndMinute, .date]) {
        self.init(selection: selection, in: range, displayedComponents: displayedComponents) { key.text() }
    }
    public init(_ key: LocalizedStringKey, selection: Binding<Date>, in range: PartialRangeThrough<Date>, displayedComponents: Components = [.hourAndMinute, .date]) {
        self.init(selection: selection, in: range, displayedComponents: displayedComponents) { key.text() }
    }
}

extension ColorPicker {
    public init(_ key: LocalizedStringKey, selection: Binding<Color>, supportsOpacity: Bool = true) {
        self.init(selection: selection, supportsOpacity: supportsOpacity) { key.text() }
    }
}

extension Link {
    public init(_ key: LocalizedStringKey, destination: URL) { self.init(destination: destination) { key.text() } }
}

extension SecureField {
    public init(_ key: LocalizedStringKey, text: Binding<String>, prompt: Text? = nil) { self.init(key.text().plain, text: text, prompt: prompt) }
}

extension TextField {
    public init(_ key: LocalizedStringKey, text: Binding<String>, prompt: Text?) { self.init(key.text().plain, text: text, prompt: prompt) }
    public init(_ key: LocalizedStringKey, text: Binding<String>, prompt: Text? = nil, axis: Axis) {
        self.init(key.text().plain, text: text, prompt: prompt, axis: axis)
    }
}
