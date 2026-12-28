/// Two buttons, named after the label as VoiceOver reads them: "Guests, Decrement" and "Guests, Increment".
public struct Stepper: View, Primitive {
    public let body: Group

    private init(_ label: Group, _ value: (() -> String)?, _ editing: @escaping (Bool) -> Void, _ move: @escaping (_ isUp: Bool) -> (() -> Void)?) {
        body = Group { tree in
            let label = tree.render(label, at: .position(0)), name = Node.title(of: [label]), value = value?()
            @MainActor func press(_ isUp: Bool) {
                guard let change = move(isUp) else { return }
                editing(true)
                change()
                editing(false)
            }
            @MainActor func half(_ isUp: Bool) -> some View {
                let word = isUp ? "Increment" : "Decrement"
                return Button { press(isUp) } label: {
                    Image(systemName: isUp ? "plus" : "minus").foregroundColor(move(isUp) == nil ? .secondary.opacity(0.5) : .primary).frame(width: 47, height: 32)
                }
                .modify { ($0.label, $0.value, $0.fades) = (name.map { "\($0), \(word)" } ?? word, value, false) }
            }
            let buttons = HStack(spacing: 0) {
                half(false)
                half(true)
            }
            .background(Color(hex: "#76768029|#76768052"), in: Capsule())
            .overlay { Color(hex: "#3c3c434d|#ebebf54c").frame(width: 1, height: 18) }
            let control = tree.adjustable(.stepper, name, value: value) { step, text in
                guard step == "adjust" else { return "Use adjust on a stepper." }
                guard text == "up" || text == "down" else { return "adjust takes up or down, not \(text.debugDescription)" }
                press(text == "up")
                return nil
            }
            return tree.render(Labeled.body(label, buttons.group, isHidden: tree.environment.hidesLabels).modify { $0.adjust = control })
        }
    }

    private static func moved<T: FixedWidthInteger>(_ value: T, by step: Int, up: Bool) -> T {
        let increasing = up == (step >= 0)
        let end = increasing ? T.max : T.min
        let room = increasing ? end &- value : value &- end
        if step.magnitude > T.Magnitude(truncatingIfNeeded: room) { return end }
        let amount = T(truncatingIfNeeded: step)
        return up ? value &+ amount : value &- amount
    }

    private init<V: Strideable>(_ value: Binding<V>, _ bounds: ClosedRange<V>?, _ step: V.Stride, _ label: Group, _ editing: @escaping (Bool) -> Void) {
        self.init(label, { spoken(value.wrappedValue) }, editing) { isUp in
            let now = value.wrappedValue
            var new: V
            if let number = now as? any FixedWidthInteger, let distance = step as? Int, let next = Self.moved(number, by: distance, up: isUp) as? V {
                new = next
            } else {
                new = now.advanced(by: isUp ? step : 0 - step)
            }
            if let bounds { new = min(max(new, bounds.lowerBound), bounds.upperBound) }
            return new == now ? nil : { value.wrappedValue = new }
        }
    }

    public init(@ViewBuilder label: () -> Group, onIncrement: (() -> Void)?, onDecrement: (() -> Void)?, onEditingChanged: @escaping (Bool) -> Void = { _ in }) {
        self.init(label(), nil, onEditingChanged) { $0 ? onIncrement : onDecrement }
    }
    public init(onIncrement: (() -> Void)?, onDecrement: (() -> Void)?, onEditingChanged: @escaping (Bool) -> Void = { _ in }, @ViewBuilder label: () -> Group) {
        self.init(label(), nil, onEditingChanged) { $0 ? onIncrement : onDecrement }
    }
    @_disfavoredOverload public init(
        _ title: some StringProtocol, onIncrement: (() -> Void)?, onDecrement: (() -> Void)?, onEditingChanged: @escaping (Bool) -> Void = { _ in }
    ) { self.init(label: { Text(String(title)) }, onIncrement: onIncrement, onDecrement: onDecrement, onEditingChanged: onEditingChanged) }

    public init<V: Strideable>(value: Binding<V>, step: V.Stride = 1, @ViewBuilder label: () -> Group, onEditingChanged: @escaping (Bool) -> Void = { _ in }) {
        self.init(value, nil, step, label(), onEditingChanged)
    }
    public init<V: Strideable>(
        value: Binding<V>, in bounds: ClosedRange<V>, step: V.Stride = 1, @ViewBuilder label: () -> Group, onEditingChanged: @escaping (Bool) -> Void = { _ in }
    ) { self.init(value, bounds, step, label(), onEditingChanged) }
    @_disfavoredOverload public init<V: Strideable>(
        value: Binding<V>, step: V.Stride = 1, onEditingChanged: @escaping (Bool) -> Void = { _ in }, @ViewBuilder label: () -> Group
    ) { self.init(value, nil, step, label(), onEditingChanged) }
    @_disfavoredOverload public init<V: Strideable>(
        value: Binding<V>, in bounds: ClosedRange<V>, step: V.Stride = 1, onEditingChanged: @escaping (Bool) -> Void = { _ in }, @ViewBuilder label: () -> Group
    ) { self.init(value, bounds, step, label(), onEditingChanged) }
    @_disfavoredOverload public init<V: Strideable>(
        _ title: some StringProtocol, value: Binding<V>, step: V.Stride = 1, onEditingChanged: @escaping (Bool) -> Void = { _ in }
    ) { self.init(value, nil, step, Text(String(title)).group, onEditingChanged) }
    @_disfavoredOverload public init<V: Strideable>(
        _ title: some StringProtocol, value: Binding<V>, in bounds: ClosedRange<V>, step: V.Stride = 1, onEditingChanged: @escaping (Bool) -> Void = { _ in }
    ) { self.init(value, bounds, step, Text(String(title)).group, onEditingChanged) }
}
