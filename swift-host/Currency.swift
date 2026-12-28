import Foundation
import FoundationInternationalization
import func Glibc.getenv

// Only apps that format or that name a locale, calendar or the like link this file, and with it ICU. See `needs_icu` in `run`.

@_cdecl("swift_host_icu") func linksICU() {}

/// The locale named by the first of these variables that is set. A name such as `C` has no region and means none.
private func locale(from variables: [String]) -> Locale? {
    for key in variables {
        guard let bytes = getenv(key), let name = String(validatingCString: bytes)?.prefix(while: { $0 != "." }), !name.isEmpty else { continue }
        return ["C", "POSIX"].contains(name) ? nil : Locale(identifier: String(name))
    }
    return nil
}

/// The region of the device: the one of `LC_ALL` or `LANG`, or else a new iPhone's.
private let device = locale(from: ["LC_ALL", "LANG"]) ?? Locale(identifier: "en_US")
private let calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.locale = device
    return calendar
}()

// These replace Linux Foundation's getters, which always answer en_001, for the app and for Foundation itself.
@_silgen_name("$s20FoundationEssentials6LocaleV7currentACvgZ")
public func currentLocale() -> Locale { device }

@_silgen_name("$s20FoundationEssentials6LocaleV19autoupdatingCurrentACvgZ")
public func autoupdatingLocale() -> Locale { device }

@_silgen_name("$s20FoundationEssentials8CalendarV7currentACvgZ")
public func currentCalendar() -> Calendar { calendar }

@_silgen_name("$s20FoundationEssentials8CalendarV19autoupdatingCurrentACvgZ")
public func autoupdatingCalendar() -> Calendar { calendar }

extension Locale {
    /// The locale for one kind of format, unless the app chose one.
    func resolved(for category: String) -> Locale {
        self == device ? locale(from: ["LC_ALL", category, "LANG"]) ?? device : self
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
