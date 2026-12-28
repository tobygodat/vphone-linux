import FoundationEssentials

/// A bar for a known share of the work, or a spinner. Nothing moves: the spinner is drawn in one position.
public struct ProgressView: View, Primitive {
    public let body: Group

    private init(_ fraction: Double?, _ label: Group, _ current: Group) {
        body = ViewBuilder.pair(label, current) { label, current in
            var node = Node(kind: "progress", value: fraction.map { "\(Int(($0 * 100).rounded()))%" } ?? "1", ordered: true)
            if let fraction { node.text.set("fraction", "\(fraction)") }
            node.parts = [label, current]
            node.title = Node.title(of: [label, current])
            return [node]
        }
    }

    public init() { self.init(nil, Group([]), Group([])) }
    public init(@ViewBuilder label: () -> Group) { self.init(nil, label(), Group([])) }
    @_disfavoredOverload public init(_ title: some StringProtocol) { self.init { Text(String(title)) } }

    public init<V: BinaryFloatingPoint>(value: V?, total: V = 1.0) {
        self.init(Self.share(value, total), Group([]), Group([]))
    }
    public init<V: BinaryFloatingPoint>(value: V?, total: V = 1.0, @ViewBuilder label: () -> Group) {
        self.init(Self.share(value, total), label(), Group([]))
    }
    public init<V: BinaryFloatingPoint>(
        value: V?, total: V = 1.0, @ViewBuilder label: () -> Group, @ViewBuilder currentValueLabel: () -> Group
    ) {
        self.init(Self.share(value, total), label(), currentValueLabel())
    }
    @_disfavoredOverload public init<S: StringProtocol, V: BinaryFloatingPoint>(_ title: S, value: V?, total: V = 1.0) {
        self.init(value: value, total: total) { Text(String(title)) }
    }

    private static func share<V: BinaryFloatingPoint>(_ value: V?, _ total: V) -> Double? {
        guard let value else { return nil }
        let share = Double(value) / Double(total)
        return share.isFinite ? min(max(share, 0), 1) : 0
    }
}

extension Node {
    /// What VoiceOver reads for a view that stands for several texts.
    static func title(of parts: [[Node]]) -> String? {
        let titles = parts.joined().flatMap { $0.leaves() }.filter { !$0.isSymbol }.compactMap { $0.label ?? $0.title }
        return titles.isEmpty ? nil : titles.joined(separator: ", ")
    }
}

public struct _ProgressLook: Sendable {
    let name: String?
    var tint: Color?
}

/// The two styles of the system. A style with its own `makeBody` does not compile.
public protocol ProgressViewStyle { var _look: _ProgressLook { get } }

public struct DefaultProgressViewStyle: ProgressViewStyle {
    public init() {}
    public var _look: _ProgressLook { _ProgressLook(name: nil) }
}

public struct CircularProgressViewStyle: ProgressViewStyle {
    public let _look: _ProgressLook
    public init() { _look = _ProgressLook(name: "circular") }
    public init(tint: Color) { _look = _ProgressLook(name: "circular", tint: tint) }
}

public struct LinearProgressViewStyle: ProgressViewStyle {
    public let _look: _ProgressLook
    public init() { _look = _ProgressLook(name: "linear") }
    public init(tint: Color) { _look = _ProgressLook(name: "linear", tint: tint) }
}

extension ProgressViewStyle where Self == DefaultProgressViewStyle { public static var automatic: Self { Self() } }
extension ProgressViewStyle where Self == CircularProgressViewStyle { public static var circular: Self { Self() } }
extension ProgressViewStyle where Self == LinearProgressViewStyle { public static var linear: Self { Self() } }

public enum ControlSize: String, CaseIterable, Hashable, Sendable { case mini, small, regular, large, extraLarge }

extension View {
    public func progressViewStyle(_ style: some ProgressViewStyle) -> some View {
        let look = style._look
        return modify {
            if let name = look.name { $0.text.set("progressStyle", "\"\(name)\"") }
            if let tint = look.tint { $0.tint = $0.tint ?? tint }
        }
    }

    /// Changes only spinners and bordered buttons.
    public func controlSize(_ size: ControlSize) -> some View {
        modify { $0.text.set("controlSize", "\"\(size.rawValue)\"") }
    }
}
