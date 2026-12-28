extension LocalizedStringKey.StringInterpolation {
    public mutating func appendInterpolation<T: FixedWidthInteger>(_ value: T, specifier: String) {
        if specifier.hasPrefix("%'") { return appendLiteral(String(specifier.dropFirst())) }
        guard let spec = Specifier(specifier, integer: true) else { return appendInterpolation(value) }
        let output = written(spec.format, UInt64(truncatingIfNeeded: value))
        if spec.decimal { appendNumber(output) } else { appendLiteral(output) }
    }

    public mutating func appendInterpolation<T: BinaryFloatingPoint>(_ value: T, specifier: String) {
        if specifier.hasPrefix("%'") { return appendLiteral(String(specifier.dropFirst())) }
        guard value.isFinite, let spec = Specifier(specifier, integer: false) else { return appendInterpolation(value) }
        let output = written(spec.format, Double(value))
        if spec.decimal { appendNumber(output, width: spec.width) } else { appendLiteral(output) }
    }
}

private struct Specifier {
    let format: String
    let decimal: Bool
    let width: Int

    init?(_ value: String, integer: Bool) {
        guard value.first == "%", let kind = value.last, (integer ? "diuoxX" : "fFeEgGaA").contains(kind) else { return nil }
        var rest = value.dropFirst().dropLast()
        let flags = rest.prefix { "-+ 0#".contains($0) }
        rest.removeFirst(flags.count)
        let width = rest.prefix { $0.isASCII && $0.isNumber }
        rest.removeFirst(width.count)
        let precision = rest.first == "." ? rest.dropFirst().prefix { $0.isASCII && $0.isNumber } : ""
        if rest.first == "." { rest.removeFirst(1 + precision.count) }
        guard flags.count <= 8, width.isEmpty || (Int(width) ?? .max) <= 512,
              precision.isEmpty || (Int(precision) ?? .max) <= 128,
              (integer ? ["", "hh", "h", "l", "ll", "q", "z", "t", "j"] : ["", "l"]).contains(String(rest)) else { return nil }
        decimal = "diufFeEgG".contains(kind)
        if !integer, decimal {
            self.width = (flags.contains("-") ? -1 : 1) * (Int(width) ?? 0)
            let fraction = precision.isEmpty ? "" : "." + precision
            format = "%" + flags.filter { "+ #".contains($0) } + fraction + String(kind).uppercased()
        } else {
            self.width = 0
            let options = value.dropFirst().dropLast(1 + rest.count)
            format = "%" + options + (integer ? "ll" : "") + String(kind)
        }
    }
}
