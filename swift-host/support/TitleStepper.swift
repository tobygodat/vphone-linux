import SwiftUI

extension Stepper {
    public init(
        _ key: LocalizedStringKey, onIncrement: (() -> Void)?, onDecrement: (() -> Void)?, onEditingChanged: @escaping (Bool) -> Void = { _ in }
    ) { self.init(label: { key.text() }, onIncrement: onIncrement, onDecrement: onDecrement, onEditingChanged: onEditingChanged) }
    public init<V: Strideable>(
        _ key: LocalizedStringKey, value: Binding<V>, step: V.Stride = 1, onEditingChanged: @escaping (Bool) -> Void = { _ in }
    ) { self.init(value: value, step: step, label: { key.text() }, onEditingChanged: onEditingChanged) }
    public init<V: Strideable>(
        _ key: LocalizedStringKey, value: Binding<V>, in bounds: ClosedRange<V>, step: V.Stride = 1, onEditingChanged: @escaping (Bool) -> Void = { _ in }
    ) { self.init(value: value, in: bounds, step: step, label: { key.text() }, onEditingChanged: onEditingChanged) }
}
