import FoundationEssentials
import Glibc
import SwiftUI

// The key of a string literal in an app without translations or Markdown. It only writes numbers as Apple's texts do:
// 1234567 as 1,234,567 and 0.5 as 0.500000. Strings.swift has the whole type, which needs all of Foundation.

public struct LocalizedStringKey: ExpressibleByStringInterpolation, Equatable, Sendable {
    let shown: String

    public init(stringLiteral value: String) { shown = value }
    public init(stringInterpolation: StringInterpolation) { shown = stringInterpolation.shown }

    @MainActor func text() -> Text { Text(verbatim: shown) }

    public struct StringInterpolation: StringInterpolationProtocol, Sendable {
        var shown = ""

        public init(literalCapacity: Int, interpolationCount: Int) { shown.reserveCapacity(literalCapacity + 8 * interpolationCount) }

        public mutating func appendLiteral(_ literal: String) { shown += literal }
        public mutating func appendInterpolation(_ value: String) { shown += value }
        public mutating func appendInterpolation(_ value: LocalizedStringKey) { shown += value.shown }
        @_disfavoredOverload public mutating func appendInterpolation<T>(_ value: T) { shown += String(describing: value) }
        public mutating func appendInterpolation<T: SignedInteger & FixedWidthInteger>(_ value: T, specifier: String? = nil) {
            shown += specifier.map { grouped(written($0, Int64(value)), $0) } ?? grouped(String(value))
        }
        public mutating func appendInterpolation<T: UnsignedInteger & FixedWidthInteger>(_ value: T, specifier: String? = nil) {
            shown += specifier.map { grouped(written($0, UInt64(value)), $0) } ?? grouped(String(value))
        }
        public mutating func appendInterpolation<T: BinaryFloatingPoint>(_ value: T, specifier: String? = nil) {
            let specifier = specifier ?? "%f"
            shown += value.isNaN ? "NaN" : value.isInfinite ? (value < 0 ? "-∞" : "∞") : grouped(written(specifier, Double(value)), specifier)
        }
        public mutating func appendInterpolation<F: FormatStyle>(_ value: F.FormatInput, format: F) where F.FormatOutput == String {
            shown += format.locale(Locale(identifier: "en")).format(value)
        }
    }
}

extension Text {
    public init(_ key: LocalizedStringKey) { self = key.text() }
}

private func written(_ specifier: String, _ value: some CVarArg) -> String {
    withVaList([value]) { list in
        var bytes = [CChar](repeating: 0, count: 400)
        let count = vsnprintf(&bytes, bytes.count, specifier, list)
        return String(decoding: bytes.prefix(max(0, min(Int(count), bytes.count - 1))).map(UInt8.init(bitPattern:)), as: UTF8.self)
    }
}

/// Puts a comma between thousands. Digits in another base or with flags stay as they are.
private func grouped(_ digits: String, _ specifier: String = "%d") -> String {
    guard specifier.utf8.dropFirst().allSatisfy({ "0123456789.hlqzjtdiufF".utf8.contains($0) }) else { return digits }
    let start = digits.utf8.first == UInt8(ascii: "-") ? 1 : 0
    var left = digits.utf8.dropFirst(start).prefix { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }.count
    guard left > 3 else { return digits }
    var result = String(digits.prefix(start))
    for character in digits.dropFirst(start) {
        result.append(character)
        left -= 1
        if left > 0, left % 3 == 0 { result += "," }
    }
    return result
}
