import Foundation
import FoundationInternationalization
import func Glibc.getenv

// Only apps that format or that name a locale, calendar or the like link this file, and with it ICU. See `needs_icu` in `run`.

@_cdecl("swift_host_icu") func linksICU() {}

extension Locale {
    func resolved(for category: String) -> Locale {
        guard self == .autoupdatingCurrent else { return self }
        for key in ["LC_ALL", category, "LANG"] {
            if let bytes = getenv(key), let name = String(validatingCString: bytes), !name.isEmpty {
                return Locale(identifier: name)
            }
        }
        return .current
    }
}

extension Text {
    public init(_ value: Double, format: FloatingPointFormatStyle<Double>.Currency) {
        self.init(format.locale(format.locale.resolved(for: "LC_MONETARY")).format(value))
    }

    public init(_ value: Int, format: IntegerFormatStyle<Int>.Percent) {
        self.init(format.locale(format.locale.resolved(for: "LC_NUMERIC")).format(value))
    }
}

extension TextField {
    @_disfavoredOverload public init(_ title: some StringProtocol, value: Binding<Double>, format: FloatingPointFormatStyle<Double>.Currency) {
        let title = String(title)
        let locale = format.locale.resolved(for: "LC_MONETARY")
        let currency = format.locale(locale)
        self.init(node: { Node(kind: "field", title: title, value: currency.format(value.wrappedValue), enter: { input in
            let number = input.wholeMatch(of: FloatingPointFormatStyle<Double>(locale: locale))?.output
                ?? input.wholeMatch(of: currency)?.output
            if let number, number.isFinite { value.wrappedValue = number }
        }, extras: NodeExtrasBox(NodeExtras(number: { value.wrappedValue }))) })
    }
}
