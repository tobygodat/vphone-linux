extension LocalizedStringKey.StringInterpolation {
    public mutating func appendInterpolation<T: FixedWidthInteger>(_ value: T, specifier: String) {
        if specifier.hasPrefix("%'") { return appendLiteral(String(specifier.dropFirst())) }
        guard let spec = NumberSpecifier(specifier, integer: true) else { return appendInterpolation(value) }
        let output = written(spec.format, UInt64(truncatingIfNeeded: value))
        if spec.decimal { appendNumber(output) } else { appendLiteral(output) }
    }

    public mutating func appendInterpolation<T: BinaryFloatingPoint>(_ value: T, specifier: String) {
        if specifier.hasPrefix("%'") { return appendLiteral(String(specifier.dropFirst())) }
        guard value.isFinite, let spec = NumberSpecifier(specifier, integer: false) else { return appendInterpolation(value) }
        let output = written(spec.format, Double(value))
        if spec.decimal { appendNumber(output, width: spec.width) } else { appendLiteral(output) }
    }
}
