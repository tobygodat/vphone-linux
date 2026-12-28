import FoundationEssentials
import func Glibc.getenv
@_spi(Resources) import SwiftUI

let numberLocale: Locale? = {
    for key in ["LC_ALL", "LC_NUMERIC", "LANG"] {
        guard let raw = getenv(key), let name = String(validatingCString: raw), !name.isEmpty else { continue }
        switch name {
        case "C", "C.UTF-8", "POSIX", "en_US", "en_US.UTF-8": return nil
        default: return Locale(identifier: name)
        }
    }
    return nil
}()

extension LocalizedStringKey.StringInterpolation {
    #if !VPHONE_VIEW_LOCALE
    public mutating func appendInterpolation<F: FormatStyle>(_ value: F.FormatInput, format: F) where F.FormatOutput == String {
        let locale = numberLocale ?? Locale(identifier: "en_US")
        appendLiteral(locale.numberText(format.locale(locale).format(value)))
    }
    #endif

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
