import FoundationEssentials

public struct Angle: Hashable, Comparable, Sendable {
    public var degrees: Double
    public var radians: Double {
        get { degrees * .pi / 180 }
        set { degrees = newValue * 180 / .pi }
    }

    public init() { degrees = 0 }
    public init(degrees: Double) { self.degrees = degrees }
    public init(radians: Double) { degrees = radians * 180 / .pi }
    public static let zero = Angle()
    public static func degrees(_ degrees: Double) -> Angle { Angle(degrees: degrees) }
    public static func radians(_ radians: Double) -> Angle { Angle(radians: radians) }
    public static func < (a: Angle, b: Angle) -> Bool { a.degrees < b.degrees }
    public static func + (a: Angle, b: Angle) -> Angle { Angle(degrees: a.degrees + b.degrees) }
    public static func - (a: Angle, b: Angle) -> Angle { Angle(degrees: a.degrees - b.degrees) }
    public static prefix func - (a: Angle) -> Angle { Angle(degrees: -a.degrees) }
    public static func * (a: Angle, b: Double) -> Angle { Angle(degrees: a.degrees * b) }
    public static func / (a: Angle, b: Double) -> Angle { Angle(degrees: a.degrees / b) }
    public static func * (a: Double, b: Angle) -> Angle { b * a }
    public static func += (a: inout Angle, b: Angle) { a = a + b }
    public static func -= (a: inout Angle, b: Angle) { a = a - b }
    public static func *= (a: inout Angle, b: Double) { a = a * b }
    public static func /= (a: inout Angle, b: Double) { a = a / b }
}

extension View {
    func effect(_ name: String, _ values: [Double], _ more: String = "") -> Group {
        guard values.allSatisfy({ $0.isFinite && abs($0) <= 1_000_000 }) else {
            Host.unsupported = "Use finite numbers up to 1000000 in \(name)."
            return group
        }
        let json = "[\"\(name)\"" + values.map { ",\($0)" }.joined() + more + "]"
        return modify { $0.order(.effect(json)) }
    }

    /// At 0 the view keeps its place, but neither checks nor taps can reach it.
    public func opacity(_ opacity: Double) -> some View {
        effect("opacity", [min(max(opacity, 0), 1)]).modify { if opacity <= 0 { $0.isHidden = true } }
    }
    public func hidden() -> some View { opacity(0) }

    public func shadow(
        color: Color = Color(white: 0, opacity: 0.33), radius: Double, x: Double = 0, y: Double = 0
    ) -> some View {
        effect("shadow", [max(0, radius), x, y], ",\"\(color.rawValue)\"")
    }
    public func blur(radius: Double, opaque: Bool = false) -> some View { effect(opaque ? "solidBlur" : "blur", [max(0, radius)]) }

    public func offset(x: Double = 0, y: Double = 0) -> some View { effect("offset", [x, y]) }
    @_alwaysEmitIntoClient public func offset(_ offset: CGSize) -> some View {
        self.offset(x: Double(offset.width), y: Double(offset.height))
    }
    public func position(x: Double = 0, y: Double = 0) -> some View { effect("position", [x, y]) }
    @_alwaysEmitIntoClient public func position(_ position: CGPoint) -> some View {
        self.position(x: Double(position.x), y: Double(position.y))
    }

    public func scaleEffect(x: Double = 1, y: Double = 1, anchor: UnitPoint = .center) -> some View {
        effect("scale", [x, y, anchor.x, anchor.y])
    }
    public func scaleEffect(_ scale: Double, anchor: UnitPoint = .center) -> some View { scaleEffect(x: scale, y: scale, anchor: anchor) }
    @_alwaysEmitIntoClient public func scaleEffect(_ scale: CGSize, anchor: UnitPoint = .center) -> some View {
        scaleEffect(x: Double(scale.width), y: Double(scale.height), anchor: anchor)
    }
    public func rotationEffect(_ angle: Angle, anchor: UnitPoint = .center) -> some View {
        effect("rotate", [angle.degrees, anchor.x, anchor.y])
    }

    public func clipShape(_ shape: some Shape, style: FillStyle = FillStyle()) -> some View {
        let look = shape._look
        if look.own != nil || look.stroke != nil { return mask { shape.fill(Color.black, style: style) }.group }
        let outline = look.outline
        let radius = outline.radius > 0 ? ",\"radius\":\(outline.radius)" : ""
        return effect("clip", [], ",{\"shape\":\"\(outline.kind.rawValue)\"\(radius)\(outline.detail)\(style.detail)}").group
    }
    public func clipped(antialiased: Bool = false) -> some View { effect("clip", [], ",{\"shape\":\"rectangle\"}") }

    @_disfavoredOverload public func overlay(_ overlay: some View, alignment: Alignment = .center) -> some View {
        above(overlay.group) { .front($0, alignment) }
    }
    public func overlay(alignment: Alignment = .center, @ViewBuilder content: () -> Group) -> some View {
        above(content()) { .front($0, alignment) }
    }
    /// Like a background, a style without a shape also fills the safe area that the view touches.
    public func overlay(_ style: some ShapeStyle, ignoresSafeAreaEdges edges: Edge.Set = .all) -> some View { overlay { style.filling(edges) } }
    public func overlay(_ style: some ShapeStyle, in shape: some Shape) -> some View { overlay { shape.fill(style) } }

    public func mask(alignment: Alignment = .center, @ViewBuilder _ mask: () -> Group) -> some View {
        above(mask()) { .mask($0, alignment) }
    }
    public func mask(_ mask: some View) -> some View { above(mask.group) { .mask($0, .center) } }

    private func above(_ top: Group, _ step: @escaping ([Node]) -> LayoutStep) -> Group {
        ViewBuilder.pair(group, top) { nodes, top in
            nodes.map { node in
                var node = node
                node.order(step(top))
                return node
            }
        }
    }

    public func zIndex(_ value: Double) -> some View { effect("z", [value]) }
    @_disfavoredOverload public func border(_ content: some ShapeStyle, width: Double = 1) -> some View {
        overlay { Rectangle().strokeBorder(content, lineWidth: width) }
    }
    /// The forms from the first SwiftUI, which later ones replace with a rounded rectangle.
    public func border(_ content: some ShapeStyle, width: Double = 1, cornerRadius: Double) -> some View {
        overlay { RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(content, lineWidth: width) }
    }
    public func background(_ content: some ShapeStyle, cornerRadius: Double) -> some View {
        background(content, in: RoundedRectangle(cornerRadius: cornerRadius))
    }
}

public struct SafeAreaRegions: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let container = Self(rawValue: 1)
    public static let keyboard = Self(rawValue: 2)
    public static let all = Self(rawValue: 3)
}

extension View {
    /// The host shows no keyboard, so only the container's edges count.
    @ViewBuilder public func ignoresSafeArea(_ regions: SafeAreaRegions, edges: Edge.Set = .all) -> some View {
        if regions.contains(.container) { ignoresSafeArea(edges: edges) } else { self }
    }
}
