import FoundationEssentials
import FoundationInternationalization

extension Text {
    @_spi(Resources) public init(localized make: @escaping (Locale?) -> Text) {
        self = make(nil)
        #if VPHONE_VIEW_LOCALE
        localized = make
        #endif
    }

    public init<F: FormatStyle>(_ value: F.FormatInput, format: F) where F.FormatOutput == String {
        self.init(value, format: format, fallback: Locale.autoupdatingCurrent.resolved(for: "LC_NUMERIC"))
    }

    public init(_ value: Double, format: FloatingPointFormatStyle<Double>.Currency) {
        self.init(value, format: format, fallback: format.locale.resolved(for: "LC_MONETARY"))
    }

    public init(_ value: Int, format: IntegerFormatStyle<Int>.Currency) {
        self.init(value, format: format, fallback: format.locale.resolved(for: "LC_MONETARY"))
    }

    public init(_ value: Int, format: IntegerFormatStyle<Int>.Percent) {
        self.init(value, format: format, fallback: format.locale.resolved(for: "LC_NUMERIC"))
    }

    private init<F: FormatStyle>(_ value: F.FormatInput, format: F, fallback: Locale) where F.FormatOutput == String {
        self.init(localized: { locale in
            let locale = locale ?? fallback
            return Text(verbatim: locale.numberText(format.locale(locale).format(value)))
        })
    }
}

extension Locale {
    @_spi(Resources) public func numberText(_ text: String) -> String {
        guard region?.identifier == "CH", groupingSeparator == "’" else { return text }
        return String(text.map { $0 == "’" ? "'" : $0 })
    }
}

#if VPHONE_VIEW_LOCALE
extension View {
    func modify(_ title: Text, _ change: @escaping (inout Node, String) -> Void) -> Group {
        guard title.localized != nil else { return modify { change(&$0, title.title) } }
        let content = group
        return Group { tree in
            let string = title.resolved(in: tree).title
            return tree.render(content.modify { change(&$0, string) })
        }
    }
}
#endif
