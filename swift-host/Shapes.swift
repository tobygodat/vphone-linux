import FoundationEssentials
import struct Foundation.CGRect
import struct Foundation.CGSize

protocol Outlined { var outline: Outline { get } }

/// The host draws its own shapes from their names, and others from their path.
public protocol Shape: View, Sendable {
    nonisolated func path(in rect: CGRect) -> Path
}

public protocol InsettableShape: Shape {}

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

    var outline: Outline {
        guard let shape = self as? any Outlined else {
            Host.unsupported = "Custom shapes are not supported."
            return Outline(kind: .rectangle)
        }
        return shape.outline
    }

    /// The shape in this style. Without one it takes the style around it.
    private func drawn(_ paint: _Paint?, _ change: (inout Outline) -> Void = { _ in }) -> Group {
        var node = Node(kind: "fill", ordered: true, extras: NodeExtrasBox(NodeExtras(shape: outline)))
        if let paint { node.style(paint) }
        change(&node.shape!)
        return Group([node])
    }

    fileprivate func lined(_ paint: _Paint?, _ style: StrokeStyle, inset: Bool = false) -> Group {
        drawn(paint) {
            $0.line = max(0, style.lineWidth)
            $0.isInset = inset
            if let pen = style.pen { $0.detail += ",\"stroke\":\(pen)" }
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
    public func stroke(lineWidth: Double = 1) -> some View { lined(nil, StrokeStyle(lineWidth: lineWidth)) }
    public func stroke(style: StrokeStyle) -> some View { lined(nil, style) }

    public func trim(from start: Double = 0, to end: Double = 1) -> some Shape {
        var outline = outline
        outline.detail += ",\"trim\":[\(min(max(start, 0), 1)),\(min(max(end, 0), 1))]"
        return EditedShape(outline: outline)
    }
}

extension InsettableShape {
    public func strokeBorder(_ content: some ShapeStyle, lineWidth: Double = 1) -> some View {
        lined(content._paint, StrokeStyle(lineWidth: lineWidth), inset: true)
    }
    public func strokeBorder(_ content: some ShapeStyle, style: StrokeStyle) -> some View { lined(content._paint, style, inset: true) }
    public func strokeBorder(lineWidth: Double = 1) -> some View { lined(nil, StrokeStyle(lineWidth: lineWidth), inset: true) }
    public func strokeBorder(style: StrokeStyle) -> some View { lined(nil, style, inset: true) }

    public func inset(by amount: Double) -> some InsettableShape {
        var outline = outline
        outline.detail += ",\"inset\":\(amount)"
        return EditedShape(outline: outline)
    }
}

public struct FillStyle: Equatable, Sendable {
    public var isEOFilled: Bool
    public var isAntialiased: Bool
    public init(eoFill: Bool = false, antialiased: Bool = true) { (isEOFilled, isAntialiased) = (eoFill, antialiased) }
    var detail: String { isEOFilled ? ",\"even\":true" : "" }
}

struct EditedShape: InsettableShape, Primitive, Outlined {
    let outline: Outline
    func path(in rect: CGRect) -> Path { outline.later(in: rect) }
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

public struct Rectangle: InsettableShape, Primitive, Outlined {
    nonisolated public init() {}
    nonisolated var outline: Outline { Outline(kind: .rectangle) }
    nonisolated public func path(in rect: CGRect) -> Path { outline.later(in: rect) }
}

public struct RoundedRectangle: InsettableShape, Primitive, Outlined {
    let radius: Double
    private var detail = ""
    nonisolated public init(cornerRadius: Double, style: RoundedCornerStyle = .continuous) { radius = min(cornerRadius, 10_000) }
    nonisolated var outline: Outline { Outline(kind: .rounded, radius: radius, detail: detail) }

    fileprivate nonisolated init(corners width: Double, _ height: Double) {
        radius = width
        if width != height { detail = ",\"cornerSize\":[\(width),\(height)]" }
    }
    @_alwaysEmitIntoClient public init(cornerSize: CGSize, style: RoundedCornerStyle = .continuous) {
        self.init(_width: Double(cornerSize.width), height: Double(cornerSize.height))
    }
    nonisolated public init(_width: Double, height: Double) { self.init(corners: _width, height) }
    nonisolated public func path(in rect: CGRect) -> Path { outline.later(in: rect) }
}

extension View {
    public func background(_ color: Color, in shape: RoundedRectangle) -> some View {
        background(color.cornerRadius(shape.radius))
    }
}

public struct UnevenRoundedRectangle: InsettableShape, Primitive, Outlined {
    let corners: [Double]
    nonisolated public init(
        topLeadingRadius: Double = 0, bottomLeadingRadius: Double = 0, bottomTrailingRadius: Double = 0,
        topTrailingRadius: Double = 0, style: RoundedCornerStyle = .continuous
    ) { corners = [topLeadingRadius, topTrailingRadius, bottomTrailingRadius, bottomLeadingRadius] }
    nonisolated var outline: Outline { Outline(kind: .uneven, detail: ",\"corners\":\(corners)") }
    nonisolated public func path(in rect: CGRect) -> Path { outline.later(in: rect) }
}

public struct Circle: InsettableShape, Primitive, Outlined {
    nonisolated public init() {}
    nonisolated var outline: Outline { Outline(kind: .circle) }
    nonisolated public func path(in rect: CGRect) -> Path { outline.later(in: rect) }
}

/// A rectangle, as on iOS outside of a widget and without `containerShape`, which the host does not have.
public struct ContainerRelativeShape: InsettableShape, Primitive, Outlined {
    public nonisolated init() {}
    nonisolated var outline: Outline { Rectangle().outline }
    public nonisolated func path(in rect: CGRect) -> Path { Rectangle().path(in: rect) }
}

public struct Capsule: InsettableShape, Primitive, Outlined {
    nonisolated public init(style: RoundedCornerStyle = .continuous) {}
    nonisolated var outline: Outline { Outline(kind: .capsule) }
    nonisolated public func path(in rect: CGRect) -> Path { outline.later(in: rect) }
}

public struct Ellipse: InsettableShape, Primitive, Outlined {
    nonisolated public init() {}
    nonisolated var outline: Outline { Outline(kind: .ellipse) }
    nonisolated public func path(in rect: CGRect) -> Path { outline.later(in: rect) }
}

public struct AnyShape: Shape, Primitive, Outlined {
    let outline: Outline
    public init(_ shape: some Shape) { outline = shape.outline }
    nonisolated public func path(in rect: CGRect) -> Path { outline.later(in: rect) }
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
