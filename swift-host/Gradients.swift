import FoundationEssentials

public struct UnitPoint: Hashable, Sendable {
    public var x: Double
    public var y: Double
    public init(x: Double = 0, y: Double = 0) { (self.x, self.y) = (x, y) }

    public static let zero = Self(x: 0, y: 0)
    public static let topLeading = Self(x: 0, y: 0)
    public static let top = Self(x: 0.5, y: 0)
    public static let topTrailing = Self(x: 1, y: 0)
    public static let leading = Self(x: 0, y: 0.5)
    public static let center = Self(x: 0.5, y: 0.5)
    public static let trailing = Self(x: 1, y: 0.5)
    public static let bottomLeading = Self(x: 0, y: 1)
    public static let bottom = Self(x: 0.5, y: 1)
    public static let bottomTrailing = Self(x: 1, y: 1)

    var json: String { "[\(x),\(y)]" }

    /// The name of a corner, a side's middle or the center.
    var name: String? {
        let names = ["topLeading", "top", "topTrailing", "leading", "center", "trailing", "bottomLeading", "bottom", "bottomTrailing"]
        guard [0, 0.5, 1].contains(x), [0, 0.5, 1].contains(y) else { return nil }
        return names[Int(y * 6 + x * 2)]
    }
}

public struct Gradient: Hashable, Sendable, ShapeStyle {
    public struct Stop: Hashable, Sendable {
        public var color: Color
        public var location: Double
        public init(color: Color, location: Double) { (self.color, self.location) = (color, location) }
    }

    public var stops: [Stop]
    let isEven: Bool

    public init(colors: [Color]) {
        stops = colors.enumerated().map { Stop(color: $1, location: Double($0) / Double(max(1, colors.count - 1))) }
        isEven = true
    }
    public init(stops: [Stop]) { (self.stops, isEven) = (stops, false) }

    var json: String { "\"stops\":[" + stops.map { "[\($0.location),\"\($0.color.rawValue)\"]" }.joined(separator: ",") + "]" }

    func paint(_ kind: String, _ entries: String) -> _Paint {
        guard (1...256).contains(stops.count), stops.allSatisfy({ $0.location.isFinite }) else {
            return .color(.clear)
        }
        return .json("{\"kind\":\"\(kind)\",\(json),\(entries)}")
    }

    public var _paint: _Paint { LinearGradient(gradient: self, startPoint: .top, endPoint: .bottom)._paint }
}

public struct LinearGradient: Hashable, Sendable, ShapeStyle {
    let gradient: Gradient
    let startPoint: UnitPoint
    let endPoint: UnitPoint

    public init(gradient: Gradient, startPoint: UnitPoint, endPoint: UnitPoint) {
        self.gradient = gradient
        self.startPoint = startPoint
        self.endPoint = endPoint
    }
    public init(colors: [Color], startPoint: UnitPoint, endPoint: UnitPoint) {
        self.init(gradient: Gradient(colors: colors), startPoint: startPoint, endPoint: endPoint)
    }
    public init(stops: [Gradient.Stop], startPoint: UnitPoint, endPoint: UnitPoint) {
        self.init(gradient: Gradient(stops: stops), startPoint: startPoint, endPoint: endPoint)
    }

    /// The drawing of older screens knows 2 to 16 evenly spaced colors between two named points.
    var plain: String? {
        guard gradient.isEven, (2...16).contains(gradient.stops.count), startPoint != endPoint,
              let start = startPoint.name, let end = endPoint.name else { return nil }
        let colors = gradient.stops.map { "\"\($0.color.rawValue)\"" }.joined(separator: ",")
        return "{\"colors\":[\(colors)],\"endPoint\":\"\(end)\",\"startPoint\":\"\(start)\"}"
    }

    public var _paint: _Paint { gradient.paint("linear", "\"from\":\(startPoint.json),\"to\":\(endPoint.json)") }
}

/// Colors along the distance from the center.
public struct RadialGradient: Hashable, Sendable, ShapeStyle {
    let gradient: Gradient
    let center: UnitPoint
    let radii: [Double]

    public init(gradient: Gradient, center: UnitPoint, startRadius: Double, endRadius: Double) {
        self.gradient = gradient
        self.center = center
        radii = [startRadius, endRadius]
    }
    public init(colors: [Color], center: UnitPoint, startRadius: Double, endRadius: Double) {
        self.init(gradient: Gradient(colors: colors), center: center, startRadius: startRadius, endRadius: endRadius)
    }
    public init(stops: [Gradient.Stop], center: UnitPoint, startRadius: Double, endRadius: Double) {
        self.init(gradient: Gradient(stops: stops), center: center, startRadius: startRadius, endRadius: endRadius)
    }
    public var _paint: _Paint { gradient.paint("radial", "\"center\":\(center.json),\"radii\":\(radii)") }
}

/// A radial gradient stretched to the shape of its view. Its radii are parts of the view's size.
public struct EllipticalGradient: Hashable, Sendable, ShapeStyle {
    let gradient: Gradient
    let center: UnitPoint
    let radii: [Double]

    public init(gradient: Gradient, center: UnitPoint = .center, startRadiusFraction: Double = 0, endRadiusFraction: Double = 0.5) {
        self.gradient = gradient
        self.center = center
        radii = [startRadiusFraction, endRadiusFraction]
    }
    public init(colors: [Color], center: UnitPoint = .center, startRadiusFraction: Double = 0, endRadiusFraction: Double = 0.5) {
        self.init(gradient: Gradient(colors: colors), center: center, startRadiusFraction: startRadiusFraction,
                  endRadiusFraction: endRadiusFraction)
    }
    public init(stops: [Gradient.Stop], center: UnitPoint = .center, startRadiusFraction: Double = 0, endRadiusFraction: Double = 0.5) {
        self.init(gradient: Gradient(stops: stops), center: center, startRadiusFraction: startRadiusFraction,
                  endRadiusFraction: endRadiusFraction)
    }
    public var _paint: _Paint { gradient.paint("elliptical", "\"center\":\(center.json),\"radii\":\(radii)") }
}

/// Colors around the center, clockwise from the right.
public struct AngularGradient: Hashable, Sendable, ShapeStyle {
    let gradient: Gradient
    let center: UnitPoint
    let angles: [Double]

    public init(gradient: Gradient, center: UnitPoint, startAngle: Angle = .zero, endAngle: Angle = .zero) {
        self.gradient = gradient
        self.center = center
        angles = [startAngle.degrees, endAngle == startAngle ? startAngle.degrees + 360 : endAngle.degrees]
    }
    public init(gradient: Gradient, center: UnitPoint, angle: Angle) {
        self.init(gradient: gradient, center: center, startAngle: angle, endAngle: angle)
    }
    public init(colors: [Color], center: UnitPoint, startAngle: Angle, endAngle: Angle) {
        self.init(gradient: Gradient(colors: colors), center: center, startAngle: startAngle, endAngle: endAngle)
    }
    public init(stops: [Gradient.Stop], center: UnitPoint, startAngle: Angle, endAngle: Angle) {
        self.init(gradient: Gradient(stops: stops), center: center, startAngle: startAngle, endAngle: endAngle)
    }
    public init(colors: [Color], center: UnitPoint, angle: Angle = .zero) {
        self.init(gradient: Gradient(colors: colors), center: center, angle: angle)
    }
    public init(stops: [Gradient.Stop], center: UnitPoint, angle: Angle = .zero) {
        self.init(gradient: Gradient(stops: stops), center: center, angle: angle)
    }
    public var _paint: _Paint { gradient.paint("angular", "\"center\":\(center.json),\"angles\":\(angles)") }
}

/// What `Color.gradient` gives: the color, slightly lighter at the top.
public struct AnyGradient: Hashable, Sendable, ShapeStyle {
    let color: Color
    public var _paint: _Paint { .json("{\"kind\":\"soft\",\"color\":\"\(color.rawValue)\"}") }
}
extension Color { public var gradient: AnyGradient { AnyGradient(color: self) } }

extension LinearGradient: View, Primitive {
    public var body: Group {
        var node = Node(kind: "fill", ordered: true)
        if let plain { node.gradient = plain } else { node.style(_paint) }
        return Group([node])
    }
}
extension RadialGradient: View {}
extension EllipticalGradient: View {}
extension AngularGradient: View {}
extension Gradient: View {}

extension ShapeStyle where Self: View {
    @MainActor public var body: some View { Rectangle().fill(self) }
}

extension ShapeStyle where Self == LinearGradient {
    public static func linearGradient(colors: [Color], startPoint: UnitPoint, endPoint: UnitPoint) -> Self {
        Self(colors: colors, startPoint: startPoint, endPoint: endPoint)
    }
    public static func linearGradient(stops: [Gradient.Stop], startPoint: UnitPoint, endPoint: UnitPoint) -> Self {
        Self(stops: stops, startPoint: startPoint, endPoint: endPoint)
    }
    public static func linearGradient(_ gradient: Gradient, startPoint: UnitPoint, endPoint: UnitPoint) -> Self {
        Self(gradient: gradient, startPoint: startPoint, endPoint: endPoint)
    }
}
extension ShapeStyle where Self == RadialGradient {
    public static func radialGradient(colors: [Color], center: UnitPoint, startRadius: Double, endRadius: Double) -> Self {
        Self(colors: colors, center: center, startRadius: startRadius, endRadius: endRadius)
    }
}
extension ShapeStyle where Self == AngularGradient {
    public static func angularGradient(colors: [Color], center: UnitPoint, startAngle: Angle, endAngle: Angle) -> Self {
        Self(colors: colors, center: center, startAngle: startAngle, endAngle: endAngle)
    }
}
