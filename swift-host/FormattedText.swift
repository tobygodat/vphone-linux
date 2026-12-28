import FoundationInternationalization

// Formats that name no locale follow the environment, as in Views.swift. Dates and other formats keep their own.
extension Text {
    public init<V: BinaryInteger>(_ value: V, format: IntegerFormatStyle<V>) {
        self.init(verbatim: format.locale(format.locale.resolved(for: "LC_NUMERIC")).format(value))
    }
    @_disfavoredOverload public init<V: BinaryInteger>(_ value: V, format: IntegerFormatStyle<V>.Percent) {
        self.init(verbatim: format.locale(format.locale.resolved(for: "LC_NUMERIC")).format(value))
    }
    public init<V: BinaryInteger>(_ value: V, format: IntegerFormatStyle<V>.Currency) {
        self.init(verbatim: format.locale(format.locale.resolved(for: "LC_MONETARY")).format(value))
    }
    public init<V: BinaryFloatingPoint>(_ value: V, format: FloatingPointFormatStyle<V>) {
        self.init(verbatim: format.locale(format.locale.resolved(for: "LC_NUMERIC")).format(value))
    }
    public init<V: BinaryFloatingPoint>(_ value: V, format: FloatingPointFormatStyle<V>.Percent) {
        self.init(verbatim: format.locale(format.locale.resolved(for: "LC_NUMERIC")).format(value))
    }
    @_disfavoredOverload public init<V: BinaryFloatingPoint>(_ value: V, format: FloatingPointFormatStyle<V>.Currency) {
        self.init(verbatim: format.locale(format.locale.resolved(for: "LC_MONETARY")).format(value))
    }
    @_disfavoredOverload public init<F: FormatStyle>(_ value: F.FormatInput, format: F) where F.FormatInput: Equatable, F.FormatOutput == String {
        self.init(verbatim: format.format(value))
    }
}
