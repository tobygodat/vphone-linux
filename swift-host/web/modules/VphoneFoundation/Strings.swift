import Foundation
import struct WebFoundation._VphoneFormat
import func WebFoundation._vphoneString

extension String {
    /// A localizable literal. Its values are placed in the translation after the lookup.
    public struct LocalizationValue: Hashable, Sendable, ExpressibleByStringInterpolation {
        let plain: String
        let format: _VphoneFormat

        public init(_ value: String) { (plain, format) = (value, _VphoneFormat()) }
        public init(stringLiteral value: String) { self.init(value) }
        public init(stringInterpolation: StringInterpolation) { (plain, format) = (stringInterpolation.plain, stringInterpolation.format) }

        func string(_ table: String?) -> String? { format.string(table: table) ?? _vphoneString(plain, table: table) }

        public struct StringInterpolation: StringInterpolationProtocol, Sendable {
            var plain = ""
            var format = _VphoneFormat()
            public init(literalCapacity: Int, interpolationCount: Int) {}
            public mutating func appendLiteral(_ literal: String) {
                plain += literal
                format.append(literal: literal)
            }
            public mutating func appendInterpolation<Value>(_ value: Value) {
                plain += String(describing: value)
                format.append(value, text: String(describing: value))
            }
            public mutating func appendInterpolation<Value: CVarArg>(_ value: Value, specifier: String) {
                plain += String(format: specifier, value)
                format.append(value, text: String(format: specifier, value), specifier: specifier)
            }
            public mutating func appendInterpolation<Style: FormatStyle>(_ value: Style.FormatInput, format style: Style)
            where Style.FormatOutput == String {
                plain += style.format(value)
                format.append(style.format(value), text: style.format(value))
            }
        }
    }

    public init(localized key: LocalizationValue, table: String? = nil, bundle: Bundle? = nil, locale: Locale = .current,
                comment: StaticString? = nil) {
        self = key.string(table) ?? key.plain
    }
    public init(localized key: StaticString, defaultValue: LocalizationValue, table: String? = nil, bundle: Bundle? = nil,
                locale: Locale = .current, comment: StaticString? = nil) {
        self = _vphoneString("\(key)", table: table) ?? defaultValue.plain
    }
}
