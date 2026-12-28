/// Looks that change nothing about the layout, so they may depend on where the view is.
public protocol VisualEffect: Sendable {
    var _changes: [_VisualChange] { get }
}

/// One change with the numbers that a transition passes through.
public struct _VisualChange: Sendable {
    let name: String
    var values: [Double]
}

public struct EmptyVisualEffect: VisualEffect {
    public init() {}
    public var _changes: [_VisualChange] { [] }
}
public struct _VisualChanges: VisualEffect {
    public let _changes: [_VisualChange]
}

extension VisualEffect {
    private func adding(_ name: String, _ values: Double...) -> _VisualChanges { _VisualChanges(_changes: _changes + [_VisualChange(name: name, values: values)]) }

    public func opacity(_ opacity: Double) -> some VisualEffect { adding("opacity", min(max(opacity, 0), 1)) }
    public func blur(radius: Double, opaque: Bool = false) -> some VisualEffect { adding(opaque ? "solidBlur" : "blur", max(0, radius)) }
    public func offset(x: Double = 0, y: Double = 0) -> some VisualEffect { adding("offset", x, y) }
    @_alwaysEmitIntoClient public func offset(_ offset: CGSize) -> some VisualEffect { self.offset(x: Double(offset.width), y: Double(offset.height)) }
    public func scaleEffect(x: Double = 1, y: Double = 1, anchor: UnitPoint = .center) -> some VisualEffect { adding("scale", x, y, anchor.x, anchor.y) }
    public func scaleEffect(_ scale: Double, anchor: UnitPoint = .center) -> some VisualEffect { scaleEffect(x: scale, y: scale, anchor: anchor) }
    @_alwaysEmitIntoClient public func scaleEffect(_ scale: CGSize, anchor: UnitPoint = .center) -> some VisualEffect {
        scaleEffect(x: Double(scale.width), y: Double(scale.height), anchor: anchor)
    }
    public func rotationEffect(_ angle: Angle, anchor: UnitPoint = .center) -> some VisualEffect { adding("rotate", angle.degrees, anchor.x, anchor.y) }
    public func rotation3DEffect(
        _ angle: Angle, axis: (x: Double, y: Double, z: Double), anchor: UnitPoint = .center, anchorZ: Double = 0, perspective: Double = 1
    ) -> some VisualEffect {
        adding("turn", angle.degrees, axis.x, axis.y, axis.z, anchor.x, anchor.y, anchorZ, perspective)
    }
    public func brightness(_ amount: Double) -> some VisualEffect { adding("brightness", amount) }
    public func contrast(_ amount: Double) -> some VisualEffect { adding("contrast", amount) }
    public func saturation(_ amount: Double) -> some VisualEffect { adding("saturation", amount) }
    public func grayscale(_ amount: Double) -> some VisualEffect { adding("saturation", 1 - amount) }
    public func hueRotation(_ angle: Angle) -> some VisualEffect { adding("hue", angle.degrees) }
}

/// A view that looks different by its place. The place is measured outside the effects, so they never move it.
private struct PlacedEffects: View {
    let content: Group
    let changes: (Located) -> [_VisualChange]

    var body: some View {
        Group { tree in
            _ = Geometry.of(tree)
            _ = Windows.of(tree)  // Without a list, only these views let a check scroll the screen.
            return tree.keep({ $0 ?? Located() }) { (spot: Located) in
                let changes = changes(spot)
                return tree.render(content).map { node in
                    var node = node
                    for change in changes {
                        node.order(.effect("[\"\(change.name)\"" + change.values.map { ",\($0)" }.joined() + "]"))
                        if change.name == "opacity", change.values[0] <= 0 { node.isHidden = true }
                    }
                    node.steps.append(.place(spot))
                    return node
                }
            }
        }
    }
}

extension View {
    /// Until the place is known, `proxy` has the size zero, as in a `GeometryReader`.
    public func visualEffect(_ effect: @escaping @Sendable (EmptyVisualEffect, GeometryProxy) -> some VisualEffect) -> some View {
        PlacedEffects(content: group) { effect(EmptyVisualEffect(), GeometryProxy(spot: $0))._changes }
    }
}

@frozen public enum ScrollTransitionPhase: Sendable {
    case topLeading, identity, bottomTrailing
    public var isIdentity: Bool { self == .identity }
    /// -1 before the visible part, 1 after it.
    public var value: Double { self == .topLeading ? -1 : self == .identity ? 0 : 1 }
}

public struct ScrollTransitionConfiguration: Sendable {
    /// How much of a view shows when it reaches its usual look.
    public struct Threshold: Sendable {
        /// The visible part of the view, and points by which the scroll view counts as smaller.
        var part: Double
        var inset = 0.0
        public static let visible = Threshold(part: 1)
        public static let hidden = Threshold(part: 0)
        public static let centered = Threshold(part: .infinity)
        public static func visible(_ amount: Double) -> Threshold { Threshold(part: min(max(amount, 0), 1)) }
        public func inset(by distance: Double) -> Threshold { Threshold(part: part, inset: inset + distance) }
        public func interpolated(towards other: Threshold, amount: Double) -> Threshold {
            Threshold(part: part + (other.part - part) * amount, inset: inset + (other.inset - inset) * amount)
        }
    }
    enum Kind: Sendable { case identity, animated, interactive(UnitCurve) }
    var kind: Kind
    var threshold = Threshold.visible

    public static let identity = Self(kind: .identity)
    public static let animated = animated()
    public static let interactive = interactive()
    public static func animated(_ animation: Animation = .default) -> Self { Self(kind: .animated, threshold: .visible(0.5)) }
    public static func interactive(timingCurve: UnitCurve = .easeInOut) -> Self { Self(kind: .interactive(timingCurve)) }
    public func threshold(_ threshold: Threshold) -> Self { Self(kind: kind, threshold: threshold) }
    public func animation(_ animation: Animation) -> Self { self }

    /// How far a view is from its usual look, 0 to 1, given the length of its part outside the scroll view.
    func distance(outside: Double, length: Double, room: Double) -> Double {
        guard length > 0 else { return 0 }
        let free = threshold.part == .infinity ? (length - room) / 2 : (1 - threshold.part) * length
        switch kind {
        case .identity: return 0
        case .animated: return outside + threshold.inset > free + 0.001 ? 1 : 0
        case .interactive(let curve):
            let whole = length - free
            return whole <= 0 ? (outside > free ? 1 : 0) : curve.value(at: min(max((outside + threshold.inset - free) / whole, 0), 1))
        }
    }
}

extension View {
    public func scrollTransition(
        _ configuration: ScrollTransitionConfiguration = .interactive, axis: Axis? = nil,
        transition: @escaping @Sendable (EmptyVisualEffect, ScrollTransitionPhase) -> some VisualEffect
    ) -> some View {
        scrollTransition(topLeading: configuration, bottomTrailing: configuration, axis: axis, transition: transition)
    }

    /// Changes the view near the ends of the scroll view around it, and nothing without one.
    public func scrollTransition(
        topLeading: ScrollTransitionConfiguration, bottomTrailing: ScrollTransitionConfiguration, axis: Axis? = nil,
        transition: @escaping @Sendable (EmptyVisualEffect, ScrollTransitionPhase) -> some VisualEffect
    ) -> some View {
        PlacedEffects(content: group) { spot in
            let usual = transition(EmptyVisualEffect(), .identity)._changes
            guard let (box, room, around) = spot.inScrollView else { return usual }
            let isVertical = (axis ?? around) == .vertical
            let (start, length) = isVertical ? (box.y - room.y, box.height) : (box.x - room.x, box.width)
            let size = isVertical ? room.height : room.width
            let before = topLeading.distance(outside: -start, length: length, room: size)
            let after = bottomTrailing.distance(outside: start + length - size, length: length, room: size)
            guard before > 0 || after > 0 else { return usual }
            let away = transition(EmptyVisualEffect(), before > 0 ? .topLeading : .bottomTrailing)._changes
            let part = before > 0 ? before : after
            guard away.count == usual.count else { return part < 0.5 ? usual : away }
            return zip(usual, away).map { from, to in
                _VisualChange(name: to.name, values: zip(from.values, to.values).map { $0 + ($1 - $0) * part })
            }
        }
    }
}
