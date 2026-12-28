import Foundation
@_spi(Resources) import SwiftUI

extension TextField where Label == Text {
    public init<Format: ParseableFormatStyle>(_ key: LocalizedStringKey, value: Binding<Format.FormatInput>, format: Format, prompt: Text? = nil)
    where Format.FormatOutput == String {
        self.init(key.text().plain, value: value, format: format, prompt: prompt)
    }
    public init<Format: ParseableFormatStyle>(_ key: LocalizedStringKey, value: Binding<Format.FormatInput?>, format: Format, prompt: Text? = nil)
    where Format.FormatOutput == String {
        self.init(key.text().plain, value: value, format: format, prompt: prompt)
    }
    public init(_ key: LocalizedStringKey, value: Binding<Double>, format: FloatingPointFormatStyle<Double>.Currency) {
        self.init(key.text().plain, value: value, format: format)
    }
    public init(
        _ key: LocalizedStringKey, text: Binding<String>, onEditingChanged: @escaping (Bool) -> Void, onCommit: @escaping () -> Void
    ) {
        self.init(key.text().plain, text: text, onEditingChanged: onEditingChanged, onCommit: onCommit)
    }
    public init(_ key: LocalizedStringKey, text: Binding<String>, onEditingChanged: @escaping (Bool) -> Void) {
        self.init(key.text().plain, text: text, onEditingChanged: onEditingChanged)
    }
    public init(_ key: LocalizedStringKey, text: Binding<String>, onCommit: @escaping () -> Void) {
        self.init(key.text().plain, text: text, onCommit: onCommit)
    }
    public init<Value>(
        _ key: LocalizedStringKey, value: Binding<Value>, formatter: Formatter,
        onEditingChanged: @escaping (Bool) -> Void = { _ in }, onCommit: @escaping () -> Void = {}
    ) {
        self.init(key.text().plain, value: value, formatter: formatter, onEditingChanged: onEditingChanged, onCommit: onCommit)
    }
}
