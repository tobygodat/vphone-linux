import Foundation

/// A field's value changes as soon as its text can be read. Text that can't be read leaves the value as it was.
extension TextField where Label == Text {
    @_disfavoredOverload public init<Format: ParseableFormatStyle>(
        _ title: some StringProtocol, value: Binding<Format.FormatInput>, format: Format, prompt: Text? = nil
    ) where Format.FormatOutput == String {
        let format = format.inEnvironment
        self.init(prompt?.title ?? String(title), shown: { format.format(value.wrappedValue) }) { input in
            // Leaving the field writes its text once more, which changes nothing.
            guard let new = format.read(input), format.format(new) != format.format(value.wrappedValue) else { return }
            value.wrappedValue = new
        }
    }
    /// An empty field stands for `nil`.
    @_disfavoredOverload public init<Format: ParseableFormatStyle>(
        _ title: some StringProtocol, value: Binding<Format.FormatInput?>, format: Format, prompt: Text? = nil
    ) where Format.FormatOutput == String {
        let format = format.inEnvironment
        let shown = { value.wrappedValue.map(format.format) ?? "" }
        self.init(prompt?.title ?? String(title), shown: shown) { input in
            let new = format.read(input)
            guard new != nil || input.isEmpty, (new.map(format.format) ?? "") != shown() else { return }
            value.wrappedValue = new
        }
    }
    public init<Format: ParseableFormatStyle>(value: Binding<Format.FormatInput>, format: Format, prompt: Text? = nil, label: () -> Text)
    where Format.FormatOutput == String {
        self.init(label().title, value: value, format: format, prompt: prompt)
    }
    public init<Format: ParseableFormatStyle>(value: Binding<Format.FormatInput?>, format: Format, prompt: Text? = nil, label: () -> Text)
    where Format.FormatOutput == String {
        self.init(label().title, value: value, format: format, prompt: prompt)
    }
}

/// A number's format, which follows the environment unless it names a locale.
private protocol NumberStyle: FormatStyle { var locale: Locale { get } }
extension FloatingPointFormatStyle: NumberStyle {}
extension FloatingPointFormatStyle.Percent: NumberStyle {}
extension IntegerFormatStyle: NumberStyle {}
extension IntegerFormatStyle.Percent: NumberStyle {}
extension Decimal.FormatStyle: NumberStyle {}
extension Decimal.FormatStyle.Percent: NumberStyle {}

/// An amount of money can also be typed without its currency.
private protocol MoneyStyle: NumberStyle {
    associatedtype Plain: ParseableFormatStyle where Plain.FormatInput == FormatInput, Plain.FormatOutput == String
    var plain: Plain { get }
}
extension FloatingPointFormatStyle.Currency: MoneyStyle { fileprivate var plain: FloatingPointFormatStyle { .init(locale: locale) } }
extension IntegerFormatStyle.Currency: MoneyStyle { fileprivate var plain: IntegerFormatStyle { .init(locale: locale) } }
extension Decimal.FormatStyle.Currency: MoneyStyle { fileprivate var plain: Decimal.FormatStyle { .init(locale: locale) } }

extension NumberStyle {
    fileprivate var resolved: Self { locale(locale.resolved(for: self is any MoneyStyle ? "LC_MONETARY" : "LC_NUMERIC")) }
}
extension MoneyStyle {
    fileprivate func readPlain(_ text: String) -> FormatInput? { try? plain.parseStrategy.parse(text) }
}

extension ParseableFormatStyle where FormatOutput == String {
    fileprivate var inEnvironment: Self { (self as? any NumberStyle)?.resolved as? Self ?? self }
    fileprivate func read(_ text: String) -> FormatInput? {
        if let value = try? parseStrategy.parse(text) { return value }
        return (self as? any MoneyStyle)?.readPlain(text) as? FormatInput
    }
}
