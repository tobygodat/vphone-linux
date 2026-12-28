/// Colors at the points of a grid that can be bent. mesh.py draws it.
public struct MeshGradient: Equatable, Sendable, ShapeStyle {
    /// A point and the ends of the four handles that shape the curves through it.
    public struct BezierPoint: Equatable, Sendable {
        public var position, leadingControlPoint, topControlPoint, trailingControlPoint, bottomControlPoint: SIMD2<Float>
        public init(
            position: SIMD2<Float>, leadingControlPoint: SIMD2<Float>, topControlPoint: SIMD2<Float>, trailingControlPoint: SIMD2<Float>,
            bottomControlPoint: SIMD2<Float>
        ) {
            (self.position, self.leadingControlPoint, self.topControlPoint) = (position, leadingControlPoint, topControlPoint)
            (self.trailingControlPoint, self.bottomControlPoint) = (trailingControlPoint, bottomControlPoint)
        }
    }
    public enum Locations: Equatable, Sendable { case points([SIMD2<Float>]), bezierPoints([BezierPoint]) }
    public enum Colors: Equatable, Sendable { case colors([Color]) }

    public var width, height: Int
    public var locations: Locations
    public var colors: Colors
    public var background: Color
    public var smoothsColors: Bool

    public init(width: Int, height: Int, locations: Locations, colors: Colors, background: Color = .clear, smoothsColors: Bool = true) {
        (self.width, self.height, self.locations, self.colors) = (width, height, locations, colors)
        (self.background, self.smoothsColors) = (background, smoothsColors)
    }
    public init(width: Int, height: Int, points: [SIMD2<Float>], colors: [Color], background: Color = .clear, smoothsColors: Bool = true) {
        self.init(width: width, height: height, locations: .points(points), colors: .colors(colors), background: background, smoothsColors: smoothsColors)
    }
    public init(
        width: Int, height: Int, bezierPoints: [BezierPoint], colors: [Color], background: Color = .clear, smoothsColors: Bool = true
    ) {
        self.init(
            width: width, height: height, locations: .bezierPoints(bezierPoints), colors: .colors(colors), background: background,
            smoothsColors: smoothsColors)
    }

    public var _paint: _Paint {
        let points = switch locations {
        case .points(let points): points.map { [$0.x, $0.y] }
        case .bezierPoints(let points):
            points.map { [$0.position, $0.leadingControlPoint, $0.topControlPoint, $0.trailingControlPoint, $0.bottomControlPoint].flatMap { [$0.x, $0.y] } }
        }
        let colors = switch colors { case .colors(let colors): colors }
        guard width > 1, height > 1, width <= 64, height <= 64, points.count == width * height, colors.count == points.count,
              points.joined().allSatisfy({ abs($0) <= 1000 }) else {
            MainActor.assumeIsolated { Host.unsupported = "A MeshGradient needs a point and a color for each place of a grid of 2 to 64 by 2 to 64." }
            return .color(.clear)
        }
        let names = colors.map { "\"\($0.rawValue)\"" }.joined(separator: ",")
        return .json("{\"kind\":\"mesh\",\"grid\":[\(width),\(height)],\"points\":\(points),\"colors\":[\(names)],"
                     + "\"ground\":\"\(background.rawValue)\",\"smooth\":\(smoothsColors)}")
    }
}

extension MeshGradient: View, Primitive {
    public var body: Group {
        var node = Node(kind: "fill", ordered: true)
        node.style(_paint)
        return Group([node])
    }
}
