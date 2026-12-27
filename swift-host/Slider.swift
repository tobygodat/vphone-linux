/// Moves in one jump: a check says where the finger lets go. Its size is Apple's, and the look of the track and knob an estimate.
public struct Slider: View, Primitive {
    public let body: Group

    private init<V: BinaryFloatingPoint>(
        _ value: Binding<V>, _ bounds: ClosedRange<V>, _ step: V.Stride?, _ label: Group, _ least: Group, _ most: Group,
        _ editing: @escaping (Bool) -> Void
    ) where V.Stride: BinaryFloatingPoint {
        let (low, high) = (Double(bounds.lowerBound), Double(bounds.upperBound))
        let stride = step.map { Double($0) }
        body = Group { tree in
            let name = Node.title(of: [tree.render(label, at: .position(0))])
            let now = min(max(Double(value.wrappedValue), low), high)
            let share = high > low ? (now - low) / (high - low) : 0
            let isShare = low == 0 && high == 1
            @MainActor func snapped(_ new: Double) -> Double {
                guard let stride, stride > 0 else { return new }
                return low + min(((new - low) / stride).rounded(), ((high - low) / stride + 1e-9).rounded(.down)) * stride
            }
            @MainActor func set(_ new: Double) {
                editing(true)
                value.wrappedValue = V(snapped(new))
                editing(false)
            }
            let control = tree.adjustable(.slider, name, value: isShare ? "\(Int((share * 100).rounded()))%" : spoken(now)) { step, text in
                switch step {
                case "slide":
                    guard let place = Double(text), (0...1).contains(place) else { return "slide takes a place on the track from 0 to 1, not \(text.debugDescription)" }
                    // UISlider keeps its place as a Float, which decides between two steps that are as far away.
                    set(low + (stride == nil ? place : Double(Float(place))) * (high - low))
                case "adjust":
                    guard let stride else { return "This slider has no step. Use slide." }
                    guard text == "up" || text == "down" else { return "adjust takes up or down, not \(text.debugDescription)" }
                    let new = min(max(now + (text == "up" ? stride : -stride), low), high)
                    if snapped(new) != Double(value.wrappedValue) { set(new) }
                default: return "Use slide or adjust on a slider."
                }
                return nil
            }
            var node = Node(kind: "slider", title: name ?? "", value: control.value, ordered: true)
            node.text.set("fraction", "\(share)")
            node.adjust = control
            let (before, after) = (tree.render(least, at: .position(1)), tree.render(most, at: .position(2)))
            if before.isEmpty && after.isEmpty { return [node] }
            return [Node(kind: "row", children: before + [node] + after, gap: 8, isSpaced: true, ordered: true)]
        }
    }

    public init<V: BinaryFloatingPoint>(
        value: Binding<V>, in bounds: ClosedRange<V> = 0...1, onEditingChanged: @escaping (Bool) -> Void = { _ in }
    ) where V.Stride: BinaryFloatingPoint { self.init(value, bounds, nil, Group([]), Group([]), Group([]), onEditingChanged) }

    public init<V: BinaryFloatingPoint>(
        value: Binding<V>, in bounds: ClosedRange<V>, step: V.Stride = 1, onEditingChanged: @escaping (Bool) -> Void = { _ in }
    ) where V.Stride: BinaryFloatingPoint { self.init(value, bounds, step, Group([]), Group([]), Group([]), onEditingChanged) }

    public init<V: BinaryFloatingPoint>(
        value: Binding<V>, in bounds: ClosedRange<V> = 0...1, @ViewBuilder label: () -> Group, onEditingChanged: @escaping (Bool) -> Void = { _ in }
    ) where V.Stride: BinaryFloatingPoint { self.init(value, bounds, nil, label(), Group([]), Group([]), onEditingChanged) }

    public init<V: BinaryFloatingPoint>(
        value: Binding<V>, in bounds: ClosedRange<V>, step: V.Stride = 1, @ViewBuilder label: () -> Group,
        onEditingChanged: @escaping (Bool) -> Void = { _ in }
    ) where V.Stride: BinaryFloatingPoint { self.init(value, bounds, step, label(), Group([]), Group([]), onEditingChanged) }

    public init<V: BinaryFloatingPoint>(
        value: Binding<V>, in bounds: ClosedRange<V> = 0...1, @ViewBuilder label: () -> Group, @ViewBuilder minimumValueLabel: () -> Group,
        @ViewBuilder maximumValueLabel: () -> Group, onEditingChanged: @escaping (Bool) -> Void = { _ in }
    ) where V.Stride: BinaryFloatingPoint {
        self.init(value, bounds, nil, label(), minimumValueLabel(), maximumValueLabel(), onEditingChanged)
    }

    public init<V: BinaryFloatingPoint>(
        value: Binding<V>, in bounds: ClosedRange<V>, step: V.Stride = 1, @ViewBuilder label: () -> Group,
        @ViewBuilder minimumValueLabel: () -> Group, @ViewBuilder maximumValueLabel: () -> Group,
        onEditingChanged: @escaping (Bool) -> Void = { _ in }
    ) where V.Stride: BinaryFloatingPoint {
        self.init(value, bounds, step, label(), minimumValueLabel(), maximumValueLabel(), onEditingChanged)
    }

    public init<V: BinaryFloatingPoint>(
        value: Binding<V>, in bounds: ClosedRange<V> = 0...1, onEditingChanged: @escaping (Bool) -> Void = { _ in },
        minimumValueLabel: some View, maximumValueLabel: some View, @ViewBuilder label: () -> Group
    ) where V.Stride: BinaryFloatingPoint {
        self.init(value, bounds, nil, label(), minimumValueLabel.group, maximumValueLabel.group, onEditingChanged)
    }

    public init<V: BinaryFloatingPoint>(
        value: Binding<V>, in bounds: ClosedRange<V>, step: V.Stride = 1, onEditingChanged: @escaping (Bool) -> Void = { _ in },
        minimumValueLabel: some View, maximumValueLabel: some View, @ViewBuilder label: () -> Group
    ) where V.Stride: BinaryFloatingPoint {
        self.init(value, bounds, step, label(), minimumValueLabel.group, maximumValueLabel.group, onEditingChanged)
    }
}
