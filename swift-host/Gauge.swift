/// A value within a range. The host draws the system's styles, from a node that `layout.py` arranges.
public struct Gauge: View, Primitive {
    public let body: Group

    private init(_ share: Double, _ name: Group, _ current: Group?, _ least: Group?, _ most: Group?) {
        let parts = GaugeStyleConfiguration(
            value: share, label: .init(body: name), currentValueLabel: current.map { .init(body: $0) },
            minimumValueLabel: least.map { .init(body: $0) }, maximumValueLabel: most.map { .init(body: $0) })
        body = Group { tree in
            guard let chosen = tree.environment[ChosenGaugeStyle.self] else { return tree.render(SystemGauge(parts, "linearCapacity").body) }
            let nodes = tree.render(chosen.make(parts).environment { $0[ChosenGaugeStyle.self] = nil }, at: .beside)
            if nodes.count == 1, nodes[0].text.contains(where: { $0.key == "gauge" }) { return nodes }
            // The views of an app's own style are one element for checks, as recorded.
            return [Node.gauge("own", share, reads: [nodes], parts: [nodes, [], [], []])]
        }
    }

    public init<V: BinaryFloatingPoint>(value: V, in bounds: ClosedRange<V> = 0...1, @ViewBuilder label: () -> Group) {
        self.init(Self.share(value, bounds), label(), nil, nil, nil)
    }
    public init<V: BinaryFloatingPoint>(
        value: V, in bounds: ClosedRange<V> = 0...1, @ViewBuilder label: () -> Group, @ViewBuilder currentValueLabel: () -> Group
    ) {
        self.init(Self.share(value, bounds), label(), currentValueLabel(), nil, nil)
    }
    public init<V: BinaryFloatingPoint>(
        value: V, in bounds: ClosedRange<V> = 0...1, @ViewBuilder label: () -> Group, @ViewBuilder currentValueLabel: () -> Group,
        @ViewBuilder minimumValueLabel: () -> Group, @ViewBuilder maximumValueLabel: () -> Group
    ) {
        self.init(Self.share(value, bounds), label(), currentValueLabel(), minimumValueLabel(), maximumValueLabel())
    }

    private static func share<V: BinaryFloatingPoint>(_ value: V, _ bounds: ClosedRange<V>) -> Double {
        let share = Double(value - bounds.lowerBound) / Double(bounds.upperBound - bounds.lowerBound)
        return share.isFinite ? min(max(share, 0), 1) : 0
    }
}

/// The parts of a gauge that a style arranges. The value is a share of the range, and labels that the app left out are nil.
public struct GaugeStyleConfiguration {
    public struct Label: View, Primitive { public let body: Group }
    public struct CurrentValueLabel: View, Primitive { public let body: Group }
    public struct MinimumValueLabel: View, Primitive { public let body: Group }
    public struct MaximumValueLabel: View, Primitive { public let body: Group }
    public let value: Double
    public let label: Label
    public let currentValueLabel: CurrentValueLabel?
    public let minimumValueLabel: MinimumValueLabel?
    public let maximumValueLabel: MaximumValueLabel?
}

@preconcurrency @MainActor public protocol GaugeStyle {
    associatedtype Body: View
    typealias Configuration = GaugeStyleConfiguration
    @ViewBuilder func makeBody(configuration: Configuration) -> Body
}

private struct SystemGauge: View, Primitive {
    let body: Group

    init(_ parts: GaugeStyleConfiguration, _ style: String) {
        let ends = ViewBuilder.pair(parts.minimumValueLabel?.body ?? Group([]), parts.maximumValueLabel?.body ?? Group([])) { least, most in
            [Node(kind: "row", children: least), Node(kind: "row", children: most)]
        }
        let names = ViewBuilder.pair(parts.label.body, parts.currentValueLabel?.body ?? Group([])) { name, current in
            [Node(kind: "row", children: name), Node(kind: "row", children: current)]
        }
        body = ViewBuilder.pair(names, ends) { names, ends in
            let (name, current, least, most) = (names[0].children!, names[1].children!, ends[0].children!, ends[1].children!)
            // The words that VoiceOver reads in each style, as recorded.
            let read = switch style {
            case "accessoryLinearCapacity": [least, name, current, most]
            case "accessoryCircularCapacity": [current.isEmpty ? name : current]
            default: [name, current]
            }
            return [Node.gauge(style, parts.value, reads: read, parts: [name, current, least, most])]
        }
    }
}

private extension Node {
    /// Without words, a gauge is no element for VoiceOver, so checks find no value either.
    static func gauge(_ style: String, _ share: Double, reads: [[Node]], parts: [[Node]]) -> Node {
        let title = title(of: reads)
        var node = Node(kind: "progress", title: title, value: title == nil ? nil : "\(Int((share * 100).rounded()))%", ordered: true)
        node.text.set("fraction", "\(share)")
        node.text.set("gauge", "\"\(style)\"")
        node.parts = parts
        return node
    }
}

/// The app's own style is a view of its own, so its @State and @Environment belong to each gauge.
private struct StyledGauge<Style: GaugeStyle>: View {
    let style: Style
    let configuration: GaugeStyleConfiguration
    var body: Group { style.makeBody(configuration: configuration).group }
}

private final class ChosenGauge {
    let make: @MainActor (GaugeStyleConfiguration) -> Group
    init(_ make: @escaping @MainActor (GaugeStyleConfiguration) -> Group) { self.make = make }
}
private enum ChosenGaugeStyle: EnvironmentKey { static var defaultValue: ChosenGauge? { nil } }

extension View {
    public func gaugeStyle<Style: GaugeStyle>(_ style: Style) -> some View {
        let chosen = ChosenGauge { StyledGauge(style: Inputs.fresh(style), configuration: $0).group }
        return group.environment { $0[ChosenGaugeStyle.self] = chosen }
    }

    /// The tint of gauges. Other controls take only a color, and leave any other style out.
    @_disfavoredOverload public func tint(_ style: some ShapeStyle) -> some View {
        // A gradient without a direction runs from the least value to the most, also around a ring.
        let gradient = style as? Gradient
        let paint = gradient.map { LinearGradient(gradient: $0, startPoint: .leading, endPoint: .trailing)._paint } ?? style._paint
        return modify {
            if case .color(let color) = paint { $0.tint = $0.tint ?? color } else {
                $0.setText("gaugeTint", paint.json)
                $0.setText("gaugeAlong", "\(gradient != nil)")
            }
        }
    }
}

public struct DefaultGaugeStyle: GaugeStyle {
    public nonisolated init() {}
    public func makeBody(configuration: Configuration) -> some View { SystemGauge(configuration, "linearCapacity") }
}
public struct LinearCapacityGaugeStyle: GaugeStyle {
    public nonisolated init() {}
    public func makeBody(configuration: Configuration) -> some View { SystemGauge(configuration, "linearCapacity") }
}
public struct AccessoryLinearGaugeStyle: GaugeStyle {
    public nonisolated init() {}
    public func makeBody(configuration: Configuration) -> some View { SystemGauge(configuration, "accessoryLinear") }
}
public struct AccessoryLinearCapacityGaugeStyle: GaugeStyle {
    public nonisolated init() {}
    public func makeBody(configuration: Configuration) -> some View { SystemGauge(configuration, "accessoryLinearCapacity") }
}
public struct AccessoryCircularGaugeStyle: GaugeStyle {
    public nonisolated init() {}
    public func makeBody(configuration: Configuration) -> some View { SystemGauge(configuration, "accessoryCircular") }
}
public struct AccessoryCircularCapacityGaugeStyle: GaugeStyle {
    public nonisolated init() {}
    public func makeBody(configuration: Configuration) -> some View { SystemGauge(configuration, "accessoryCircularCapacity") }
}

extension GaugeStyle where Self == DefaultGaugeStyle { public static var automatic: Self { Self() } }
extension GaugeStyle where Self == LinearCapacityGaugeStyle { public static var linearCapacity: Self { Self() } }
extension GaugeStyle where Self == AccessoryLinearGaugeStyle { public static var accessoryLinear: Self { Self() } }
extension GaugeStyle where Self == AccessoryLinearCapacityGaugeStyle { public static var accessoryLinearCapacity: Self { Self() } }
extension GaugeStyle where Self == AccessoryCircularGaugeStyle { public static var accessoryCircular: Self { Self() } }
extension GaugeStyle where Self == AccessoryCircularCapacityGaugeStyle { public static var accessoryCircularCapacity: Self { Self() } }
