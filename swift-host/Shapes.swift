import FoundationEssentials
import struct Foundation.CGRect
import struct Foundation.CGSize

public protocol Shape: View, Animatable, Sendable {
    nonisolated var animatableData: AnimatableData { get set }
    nonisolated func path(in rect: CGRect) -> Path
    nonisolated var _look: _Look { get }
}

public protocol InsettableShape: Shape {
    associatedtype InsetShape: InsettableShape
    nonisolated func inset(by amount: CGFloat) -> InsetShape
}

/// The host draws its own shapes from their names, and an app's from their path in the room that they get.
public struct _Look: Sendable {
    var outline: Outline
    var own: OwnLook?
    /// Set if this shape is the line along another one.
    var stroke: StrokeStyle?
    init(_ outline: Outline) { self.outline = outline }
}

/// What a shape of the app's needs. The rest is in OwnShapes.swift, which apps without such shapes don't link.
class OwnLook: @unchecked Sendable {
    /// The path, or the line along it.
    func path(in rect: CGRect, along stroke: StrokeStyle?) -> Path { Path() }
    func trimmed(from start: Double, to end: Double) -> OwnLook { self }
    /// A node with the outline of the path, after the change.
    @MainActor func drawn(_ change: @escaping (inout Node) -> Void) -> Group { Group([]) }
}

public struct StrokeStyle: Equatable, Sendable {
    public enum LineCap: String, Sendable { case butt, round, square }
    public enum LineJoin: String, Sendable { case miter, round, bevel }
    public var lineWidth: Double
    public var lineCap: LineCap
    public var lineJoin: LineJoin
    public var miterLimit: Double
    public var dash: [Double]
    public var dashPhase: Double

    public init(
        lineWidth: Double = 1, lineCap: LineCap = .butt, lineJoin: LineJoin = .miter, miterLimit: Double = 10,
        dash: [Double] = [], dashPhase: Double = 0
    ) {
        self.lineWidth = lineWidth
        self.lineCap = lineCap
        self.lineJoin = lineJoin
        self.miterLimit = miterLimit
        self.dash = dash
        self.dashPhase = dashPhase
    }

    /// Everything but the width, as JSON, unless it is the usual.
    var pen: String? {
        guard lineCap != .butt || lineJoin != .miter || miterLimit != 10 || !dash.isEmpty else { return nil }
        return "[\"\(lineCap.rawValue)\",\"\(lineJoin.rawValue)\",\(miterLimit),\(dash),\(dashPhase)]"
    }
    /// Swift converts one CGFloat to a Double by itself, but not an array of them.
    @_disfavoredOverload @_alwaysEmitIntoClient public init(
        lineWidth: Double = 1, lineCap: LineCap = .butt, lineJoin: LineJoin = .miter, miterLimit: Double = 10,
        dash: [CGFloat], dashPhase: Double = 0
    ) {
        self.init(lineWidth: lineWidth, lineCap: lineCap, lineJoin: lineJoin, miterLimit: miterLimit, dash: dash.map { Double($0) }, dashPhase: dashPhase)
    }
}

extension Shape {
    public var body: Group { drawn(nil) }

    /// The shape in this style. Without one it takes the style around it.
    private func drawn(_ paint: _Paint?, _ change: @escaping (inout Outline) -> Void = { _ in }) -> Group {
        let look = _look
        func finish(_ node: inout Node) {
            if let paint { node.style(paint) }
            if let stroke = look.stroke { node.shape!.draw(stroke) }
            change(&node.shape!)
        }
        if let own = look.own { return own.drawn(finish) }
        var node = Node(kind: "fill", ordered: true, extras: NodeExtrasBox(NodeExtras(shape: look.outline)))
        finish(&node)
        return Group([node])
    }

    fileprivate func lined(_ paint: _Paint?, _ style: StrokeStyle, inset: Bool = false) -> Group {
        refuseSecondStroke()
        return drawn(paint) {
            $0.draw(style)
            $0.isInset = inset
        }
    }

    public func fill(_ content: some ShapeStyle, style: FillStyle = FillStyle()) -> FilledShape<Self> {
        FilledShape(shape: self, body: drawn(content._paint) { $0.detail += style.detail })
    }
    public func fill(style: FillStyle = FillStyle()) -> some View { drawn(nil) { $0.detail += style.detail } }

    public func stroke(_ content: some ShapeStyle, lineWidth: Double = 1) -> some View {
        lined(content._paint, StrokeStyle(lineWidth: lineWidth))
    }
    public func stroke(_ content: some ShapeStyle, style: StrokeStyle) -> some View { lined(content._paint, style) }
    /// The line is a shape too, which can be filled, scaled and moved.
    public func stroke(lineWidth: Double = 1) -> StrokedShape { stroke(style: StrokeStyle(lineWidth: lineWidth)) }
    public func stroke(style: StrokeStyle) -> StrokedShape {
        refuseSecondStroke()
        var look = _look
        look.stroke = style
        return StrokedShape(_look: look)
    }
    private func refuseSecondStroke() { if _look.stroke != nil { Host.unsupported = "The stroke of a stroke is not supported." } }

    public func trim(from start: Double = 0, to end: Double = 1) -> some Shape {
        var look = _look
        look.own = look.own?.trimmed(from: start, to: end)
        look.outline.detail += ",\"trim\":[\(min(max(start, 0), 1)),\(min(max(end, 0), 1))]"
        return EditedShape(_look: look)
    }
}

extension InsettableShape {
    public func strokeBorder(_ content: some ShapeStyle, lineWidth: Double = 1) -> some View {
        bordered(content._paint, StrokeStyle(lineWidth: lineWidth))
    }
    public func strokeBorder(_ content: some ShapeStyle, style: StrokeStyle) -> some View { bordered(content._paint, style) }
    public func strokeBorder(lineWidth: Double = 1) -> some View { bordered(nil, StrokeStyle(lineWidth: lineWidth)) }
    public func strokeBorder(style: StrokeStyle) -> some View { bordered(nil, style) }

    private func bordered(_ paint: _Paint?, _ style: StrokeStyle) -> Group {
        if _look.own != nil { return inset(by: CGFloat(style.lineWidth / 2)).lined(paint, style) }
        return lined(paint, style, inset: true)
    }
}

public struct FillStyle: Equatable, Sendable {
    public var isEOFilled: Bool
    public var isAntialiased: Bool
    public init(eoFill: Bool = false, antialiased: Bool = true) { (isEOFilled, isAntialiased) = (eoFill, antialiased) }
    var detail: String { isEOFilled ? ",\"even\":true" : "" }
}

extension Outline {
    fileprivate mutating func draw(_ style: StrokeStyle) {
        line = max(0, style.lineWidth)
        if let pen = style.pen { detail += ",\"stroke\":\(pen)" }
    }
}

extension _Look {
    func path(in rect: CGRect) -> Path {
        own?.path(in: rect, along: stroke) ?? outline.later(in: rect, along: stroke)
    }
    func inset(by amount: CGFloat) -> EditedShape {
        var look = self
        look.outline.detail += ",\"inset\":\(Double(amount))"
        return EditedShape(_look: look)
    }
}

public struct EditedShape: InsettableShape, Primitive {
    nonisolated public let _look: _Look
    nonisolated public func path(in rect: CGRect) -> Path { _look.path(in: rect) }
    nonisolated public func inset(by amount: CGFloat) -> EditedShape { _look.inset(by: amount) }
}

public struct StrokedShape: Shape, Primitive {
    nonisolated public let _look: _Look
    nonisolated public func path(in rect: CGRect) -> Path { _look.path(in: rect) }
}

/// A filled shape that can get more fills and strokes on top.
public struct FilledShape<Content: Shape>: View, Primitive {
    let shape: Content
    public let body: Group

    private func adding(_ top: some View) -> Self {
        let top = top.group
        return Self(shape: shape, body: ViewBuilder.pair(body, top) { nodes, top in
            nodes.map { node in
                var node = node
                node.order(.front(top, .center))
                return node
            }
        })
    }
    public func fill(_ content: some ShapeStyle) -> Self { adding(shape.fill(content)) }
    public func stroke(_ content: some ShapeStyle, lineWidth: Double = 1) -> Self { adding(shape.stroke(content, lineWidth: lineWidth)) }
    public func stroke(_ content: some ShapeStyle, style: StrokeStyle) -> Self { adding(shape.stroke(content, style: style)) }
}

extension FilledShape where Content: InsettableShape {
    public func strokeBorder(_ content: some ShapeStyle, lineWidth: Double = 1) -> Self {
        adding(shape.strokeBorder(content, lineWidth: lineWidth))
    }
    public func strokeBorder(_ content: some ShapeStyle, style: StrokeStyle) -> Self {
        adding(shape.strokeBorder(content, style: style))
    }
}

public enum RoundedCornerStyle: Sendable { case circular, continuous }

public struct Rectangle: InsettableShape, Primitive {
    nonisolated public init() {}
    nonisolated public var _look: _Look { _Look(Outline(kind: .rectangle)) }
    nonisolated public func path(in rect: CGRect) -> Path { _look.path(in: rect) }
    nonisolated public func inset(by amount: CGFloat) -> EditedShape { _look.inset(by: amount) }
}

public struct RoundedRectangle: InsettableShape, Primitive {
    let radius: Double
    private var detail = ""
    nonisolated public init(cornerRadius: Double, style: RoundedCornerStyle = .continuous) { radius = min(cornerRadius, 10_000) }
    nonisolated public var _look: _Look { _Look(Outline(kind: .rounded, radius: radius, detail: detail)) }

    fileprivate nonisolated init(corners width: Double, _ height: Double) {
        radius = width
        if width != height { detail = ",\"cornerSize\":[\(width),\(height)]" }
    }
    @_alwaysEmitIntoClient public init(cornerSize: CGSize, style: RoundedCornerStyle = .continuous) {
        self.init(_width: Double(cornerSize.width), height: Double(cornerSize.height))
    }
    nonisolated public init(_width: Double, height: Double) { self.init(corners: _width, height) }
    nonisolated public func path(in rect: CGRect) -> Path { _look.path(in: rect) }
    nonisolated public func inset(by amount: CGFloat) -> EditedShape { _look.inset(by: amount) }
}

extension View {
    public func background(_ color: Color, in shape: RoundedRectangle) -> some View {
        background(color.cornerRadius(shape.radius))
    }
}

public struct UnevenRoundedRectangle: InsettableShape, Primitive {
    let corners: [Double]
    nonisolated public init(
        topLeadingRadius: Double = 0, bottomLeadingRadius: Double = 0, bottomTrailingRadius: Double = 0,
        topTrailingRadius: Double = 0, style: RoundedCornerStyle = .continuous
    ) { corners = [topLeadingRadius, topTrailingRadius, bottomTrailingRadius, bottomLeadingRadius] }
    nonisolated public var _look: _Look { _Look(Outline(kind: .uneven, detail: ",\"corners\":\(corners)")) }
    nonisolated public func path(in rect: CGRect) -> Path { _look.path(in: rect) }
    nonisolated public func inset(by amount: CGFloat) -> EditedShape { _look.inset(by: amount) }
}

public struct Circle: InsettableShape, Primitive {
    nonisolated public init() {}
    nonisolated public var _look: _Look { _Look(Outline(kind: .circle)) }
    nonisolated public func path(in rect: CGRect) -> Path { _look.path(in: rect) }
    nonisolated public func inset(by amount: CGFloat) -> EditedShape { _look.inset(by: amount) }
}

/// The corners of the `containerShape` around it, or a rectangle without one. Its `path(in:)` is always a rectangle.
public struct ContainerRelativeShape: InsettableShape, Primitive {
    nonisolated public init() {}
    nonisolated public var _look: _Look { _Look(Outline(kind: .container)) }
    nonisolated public func path(in rect: CGRect) -> Path { _look.path(in: rect) }
    nonisolated public func inset(by amount: CGFloat) -> EditedShape { _look.inset(by: amount) }
}

public struct Capsule: InsettableShape, Primitive {
    nonisolated public init(style: RoundedCornerStyle = .continuous) {}
    nonisolated public var _look: _Look { _Look(Outline(kind: .capsule)) }
    nonisolated public func path(in rect: CGRect) -> Path { _look.path(in: rect) }
    nonisolated public func inset(by amount: CGFloat) -> EditedShape { _look.inset(by: amount) }
}

public struct Ellipse: InsettableShape, Primitive {
    nonisolated public init() {}
    nonisolated public var _look: _Look { _Look(Outline(kind: .ellipse)) }
    nonisolated public func path(in rect: CGRect) -> Path { _look.path(in: rect) }
    nonisolated public func inset(by amount: CGFloat) -> EditedShape { _look.inset(by: amount) }
}

public struct AnyShape: Shape, Primitive {
    nonisolated public let _look: _Look
    nonisolated public init(_ shape: some Shape) { _look = shape._look }
    nonisolated public func path(in rect: CGRect) -> Path { _look.path(in: rect) }
}

extension Shape where Self == Rectangle { public static var rect: Rectangle { Rectangle() } }
extension Shape where Self == RoundedRectangle {
    public static func rect(cornerRadius: Double, style: RoundedCornerStyle = .continuous) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: style)
    }
}
extension Shape where Self == UnevenRoundedRectangle {
    public static func rect(
        topLeadingRadius: Double = 0, bottomLeadingRadius: Double = 0, bottomTrailingRadius: Double = 0,
        topTrailingRadius: Double = 0, style: RoundedCornerStyle = .continuous
    ) -> UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: topLeadingRadius, bottomLeadingRadius: bottomLeadingRadius,
                               bottomTrailingRadius: bottomTrailingRadius, topTrailingRadius: topTrailingRadius)
    }
}
extension Shape where Self == Circle { public static var circle: Circle { Circle() } }
extension Shape where Self == Capsule { public static var capsule: Capsule { Capsule() } }
extension Shape where Self == Ellipse { public static var ellipse: Ellipse { Ellipse() } }

extension Color: View, Primitive {
    public var body: Group { Group([Node(kind: "fill", foreground: self, ordered: true)]) }
}

extension RoundedColor: View, Primitive {
    public var body: Group {
        Group([Node(kind: "fill", foreground: color, ordered: true,
                    extras: NodeExtrasBox(NodeExtras(shape: Outline(kind: .rounded, radius: radius))))])
    }
}
