// Joins the default host's string tables (support/Strings.swift, above) to this engine's own text types.

/// A literal with interpolated values, looked up as Xcode names it, such as `%lld items`.
public struct _VphoneFormat: Hashable, @unchecked Sendable {
    private var literal = _VphoneKey.StringInterpolation(literalCapacity: 0, interpolationCount: 0)
    public init() {}

    public static func == (a: Self, b: Self) -> Bool { a.key == b.key }
    public func hash(into hasher: inout Hasher) { hasher.combine(literal.format) }

    public mutating func append(literal text: String) { literal.appendLiteral(text) }
    public mutating func append(_ value: Any, text: String, specifier: String? = nil) {
        literal.append(value, text: text, specifier: specifier)
    }

    private var key: _VphoneKey { _VphoneKey(stringInterpolation: literal) }

    /// The app's string with the values in place, or nil when it has none.
    public func string(table: String? = nil) -> String? { key.found(table: table) }

    public func markdown() -> String? {
        var copy = literal
        var changed = false
        for (index, argument) in literal.arguments.enumerated() {
            guard case .text(let value) = argument, _InlineMarkdown.hasMarkup(value) else { continue }
            var escaped = ""
            for c in value {
                if "\\&*_`~[]".contains(c) { escaped.append("\\") }
                escaped.append(c)
            }
            copy.arguments[index] = .text(escaped)
            changed = true
        }
        guard changed else { return nil }
        let key = _VphoneKey(stringInterpolation: copy)
        return key.found(table: nil) ?? StringTables.main.format(key.key, key.arguments)
    }
}

/// A key's string, or nil when the app has none.
public func _vphoneString(_ key: String, table: String? = nil) -> String? { _VphoneKey(key).found(table: table) }

extension _VphoneKey {
    fileprivate func found(table: String?) -> String? {
        let tables = StringTables.main
        return tables.tables[table ?? "Localizable"]?[key].map { tables.text($0, arguments) }
    }
}

extension _VphoneKey.StringInterpolation {
    fileprivate mutating func append(_ value: Any, text: String, specifier: String?) {
        switch value {
        case let value as any SignedInteger & FixedWidthInteger:
            append(.integer(Int64(value)), specifier ?? (value.bitWidth > 32 ? "%lld" : "%d"))
        case let value as any UnsignedInteger & FixedWidthInteger:
            append(.unsigned(UInt64(value)), specifier ?? (value.bitWidth > 32 ? "%llu" : "%u"))
        case let value as Double: append(.real(value), specifier ?? "%lf")
        case let value as Float: append(.real(Double(value)), specifier ?? "%f")
        default: append(.text(text), specifier ?? "%@")
        }
    }
}
