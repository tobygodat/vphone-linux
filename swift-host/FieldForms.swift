import Foundation

/// `onEditingChanged` runs only around a new value, and `onCommit` when a check presses Return.
extension TextField where Label == Text {
    @_disfavoredOverload public init(
        _ title: some StringProtocol, text: Binding<String>, onEditingChanged: @escaping (Bool) -> Void, onCommit: @escaping () -> Void
    ) {
        self.init(String(title), shown: { text.wrappedValue }, submit: onCommit) { input in
            guard input != text.wrappedValue else { return }
            onEditingChanged(true)
            text.wrappedValue = input
            onEditingChanged(false)
        }
    }
    @_disfavoredOverload public init(_ title: some StringProtocol, text: Binding<String>, onEditingChanged: @escaping (Bool) -> Void) {
        self.init(title, text: text, onEditingChanged: onEditingChanged, onCommit: {})
    }
    @_disfavoredOverload public init(_ title: some StringProtocol, text: Binding<String>, onCommit: @escaping () -> Void) {
        self.init(String(title), shown: { text.wrappedValue }, submit: onCommit) { text.wrappedValue = $0 }
    }

    /// Text that the formatter can't read leaves the value as it was.
    @_disfavoredOverload public init<Value>(
        _ title: some StringProtocol, value: Binding<Value>, formatter: Formatter,
        onEditingChanged: @escaping (Bool) -> Void = { _ in }, onCommit: @escaping () -> Void = {}
    ) {
        self.init(String(title), shown: { formatter.string(for: value.wrappedValue) ?? "" }, submit: onCommit) { input in
            // Leaving the field writes its text once more, which changes nothing.
            guard let new = formatter.read(input) as Value?, formatter.string(for: new) != formatter.string(for: value.wrappedValue) else { return }
            onEditingChanged(true)
            value.wrappedValue = new
            onEditingChanged(false)
        }
    }
}

extension Formatter {
    @MainActor fileprivate func read<Value>(_ text: String) -> Value? {
        if let formatter = self as? DateFormatter { return formatter.date(from: text) as? Value }
        guard let formatter = self as? NumberFormatter else {
            Host.unsupported = "A TextField can read a NumberFormatter or a DateFormatter, not a \(type(of: self))."
            return nil
        }
        guard let number = formatter.number(from: text) else { return nil }
        let values: [Any] = [number.doubleValue, number.intValue, number.floatValue, number.decimalValue, number, number.int64Value, number.int32Value]
        return values.lazy.compactMap { $0 as? Value }.first
    }
}
