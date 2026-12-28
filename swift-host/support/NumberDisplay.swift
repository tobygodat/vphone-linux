import FoundationEssentials
import Glibc
@_spi(Resources) import SwiftUI

// The key of a string literal in an app without translations or Markdown. It only writes numbers as Apple's texts do:
// 1234567 as 1,234,567 and 0.5 as 0.500000. Strings.swift has the whole type, which needs all of Foundation.

public struct LocalizedStringKey: ExpressibleByStringInterpolation, Equatable, Sendable {
    #if VPHONE_VIEW_LOCALE
    private let parts: [Part]

    public init(stringLiteral value: String) { parts = [.literal(value)] }
    public init(stringInterpolation: StringInterpolation) { parts = stringInterpolation.parts }

    @MainActor func text() -> Text {
        if parts.count == 1, case .literal(let value) = parts[0] { return Text(verbatim: value) }
        return Text(localized: { locale in
            var shown = ""
            for part in parts {
                switch part {
                case .literal(let value): shown += value
                case .digits(let value, let width): shown += grouped(value, locale: locale ?? numberLocale, width: width)
                case .formatted(let style): shown += style.render(locale ?? numberLocale ?? Locale(identifier: "en_US"))
                }
            }
            return Text(verbatim: shown)
        })
    }

    fileprivate enum Part: Equatable, Sendable {
        case literal(String)
        case digits(String, Int)
        case formatted(StyledValue)
    }

    fileprivate final class StyledValue: Equatable, Sendable {
        let render: @Sendable (Locale) -> String
        init(_ render: @escaping @Sendable (Locale) -> String) { self.render = render }
        static func == (lhs: StyledValue, rhs: StyledValue) -> Bool { lhs === rhs }
    }
    #else
    let shown: String

    public init(stringLiteral value: String) { shown = value }
    public init(stringInterpolation: StringInterpolation) { shown = stringInterpolation.shown }

    @MainActor func text() -> Text { Text(verbatim: shown) }
    #endif

    public struct StringInterpolation: StringInterpolationProtocol, Sendable {
        #if VPHONE_VIEW_LOCALE
        fileprivate var parts: [Part] = []

        public init(literalCapacity: Int, interpolationCount: Int) { parts.reserveCapacity(2 * interpolationCount + 1) }

        public mutating func appendLiteral(_ literal: String) { if !literal.isEmpty { parts.append(.literal(literal)) } }
        public mutating func appendInterpolation(_ value: LocalizedStringKey) { parts += value.parts }
        mutating func appendNumber(_ digits: String, width: Int = 0) { parts.append(.digits(digits, width)) }
        public mutating func appendInterpolation<F: FormatStyle & Sendable>(_ value: F.FormatInput, format: F)
            where F.FormatInput: Sendable, F.FormatOutput == String {
            parts.append(.formatted(StyledValue { $0.numberText(format.locale($0).format(value)) }))
        }
        @_disfavoredOverload public mutating func appendInterpolation<F: FormatStyle>(_ value: F.FormatInput, format: F) where F.FormatOutput == String {
            appendLiteral(format.locale(numberLocale ?? Locale(identifier: "en_US")).format(value))
        }
        #else
        var shown = ""

        public init(literalCapacity: Int, interpolationCount: Int) { shown.reserveCapacity(literalCapacity + 8 * interpolationCount) }

        public mutating func appendLiteral(_ literal: String) { shown += literal }
        public mutating func appendInterpolation(_ value: LocalizedStringKey) { shown += value.shown }
        mutating func appendNumber(_ digits: String, width: Int = 0) { shown += grouped(digits, locale: numberLocale, width: width) }
        public mutating func appendInterpolation<F: FormatStyle>(_ value: F.FormatInput, format: F) where F.FormatOutput == String {
            let locale = numberLocale ?? Locale(identifier: "en_US")
            shown += locale.numberText(format.locale(locale).format(value))
        }
        #endif

        public mutating func appendInterpolation(_ value: String) { appendLiteral(value) }
        @_disfavoredOverload public mutating func appendInterpolation<T>(_ value: T) { appendLiteral(String(describing: value)) }
        public mutating func appendInterpolation<T: FixedWidthInteger>(_ value: T) { appendNumber(String(value)) }
        public mutating func appendInterpolation<T: BinaryFloatingPoint>(_ value: T) {
            if value.isNaN { appendLiteral("NaN") }
            else if value.isInfinite { appendLiteral(value < 0 ? "-∞" : "∞") }
            else { appendNumber(written("%f", Double(value))) }
        }
    }
}

extension Text {
    public init(_ key: LocalizedStringKey) { self = key.text() }
}

private let numberLocale: Locale? = {
    for key in ["LC_ALL", "LC_NUMERIC", "LANG"] {
        guard let raw = getenv(key), let name = String(validatingCString: raw), !name.isEmpty else { continue }
        switch name {
        case "C", "C.UTF-8", "POSIX", "en_US", "en_US.UTF-8": return nil
        default: return Locale(identifier: name)
        }
    }
    return nil
}()

func written(_ format: String, _ value: some CVarArg) -> String {
    withVaList([value]) { list in
        var bytes = [CChar](repeating: 0, count: 513)
        let count = vsnprintf(&bytes, bytes.count, format, list)
        guard count >= 0, count < bytes.count else { return "" }
        return String(decoding: bytes.prefix(Int(count)).map(UInt8.init(bitPattern:)), as: UTF8.self)
    }
}

private func grouped(_ digits: String, locale: Locale?, width: Int) -> String {
    let start = digits.firstIndex(where: \.isNumber) ?? digits.endIndex
    let whole = digits[start...].prefix(while: \.isNumber)
    let rest = digits[whole.endIndex...]
    let group = locale.map { $0.numberText($0.groupingSeparator ?? ",") } ?? ","
    let stride = locale?.region?.identifier == "IN" ? 2 : 3
    var result = String(digits[..<start])
    let count = whole.count
    for (index, digit) in whole.enumerated() {
        let remaining = count - index
        if index > 0, remaining >= 3, (remaining - 3) % stride == 0 { result += group }
        result.append(digit)
    }
    if rest.first == "." { result += (locale?.decimalSeparator ?? ".") + rest[digits.index(after: whole.endIndex)...] }
    else { result += rest }
    if width > result.count { return String(repeating: " ", count: width - result.count) + result }
    if -width > result.count { result += String(repeating: " ", count: -width - result.count) }
    return result
}
