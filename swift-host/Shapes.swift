import FoundationEssentials

/// The outline of a fill node. Its color, gradient or line width are on the node.
struct Outline: Hashable {
    enum Kind: String { case rectangle, rounded, circle, capsule, ellipse }
    var kind: Kind
    var radius: Double = 0
    var line: Double?
    var isInset = false
}

protocol Outlined { var outline: Outline { get } }

/// The host draws its own shapes. It has no Path, so apps cannot define new ones.
public protocol Shape: View, Sendable {}

extension Shape {
    public var body: Group { drawn { _ in } }

    fileprivate func drawn(_ change: (inout Node) -> Void) -> Group {
        guard let outline = (self as? any Outlined)?.outline else {
            Host.unsupported = "Custom shapes are not supported."
            return Group([])
        }
        var node = Node(kind: "fill", shape: outline, ordered: true)
        change(&node)
        return Group([node])
    }

    private func line(_ color: Color, _ width: Double, inset: Bool) -> Group {
        drawn {
            $0.foreground = color
            $0.shape?.line = width
            $0.shape?.isInset = inset
        }
    }

    public func fill(_ color: Color) -> some View { drawn { $0.foreground = color } }
    public func fill(_ material: Material) -> some View { drawn { $0.foreground = material.color } }
    public func fill(_ gradient: LinearGradient) -> some View { drawn { $0.gradient = gradient } }
    public func stroke(_ color: Color, lineWidth: Double = 1) -> some View { line(color, lineWidth, inset: false) }
    public func strokeBorder(_ color: Color, lineWidth: Double = 1) -> some View { line(color, lineWidth, inset: true) }
}

public enum RoundedCornerStyle: Sendable { case circular, continuous }

public struct Rectangle: Shape, Primitive, Outlined {
    nonisolated public init() {}
    nonisolated var outline: Outline { Outline(kind: .rectangle) }
}

public struct RoundedRectangle: Shape, Primitive, Outlined {
    let radius: Double
    nonisolated public init(cornerRadius: Double, style: RoundedCornerStyle = .continuous) { radius = cornerRadius }
    nonisolated var outline: Outline { Outline(kind: .rounded, radius: radius) }
}

public struct Circle: Shape, Primitive, Outlined {
    nonisolated public init() {}
    nonisolated var outline: Outline { Outline(kind: .circle) }
}

public struct Capsule: Shape, Primitive, Outlined {
    nonisolated public init(style: RoundedCornerStyle = .continuous) {}
    nonisolated var outline: Outline { Outline(kind: .capsule) }
}

public struct Ellipse: Shape, Primitive, Outlined {
    nonisolated public init() {}
    nonisolated var outline: Outline { Outline(kind: .ellipse) }
}

extension Shape where Self == Rectangle { public static var rect: Rectangle { Rectangle() } }
extension Shape where Self == RoundedRectangle {
    public static func rect(cornerRadius: Double, style: RoundedCornerStyle = .continuous) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: style)
    }
}
extension Shape where Self == Circle { public static var circle: Circle { Circle() } }
extension Shape where Self == Capsule { public static var capsule: Capsule { Capsule() } }

extension Color: View, Primitive {
    public var body: Group { Group([Node(kind: "fill", foreground: self, ordered: true)]) }

    @MainActor public func edgesIgnoringSafeArea(_ edges: Edge.Set) -> some View {
        if edges != .all { Host.unsupported = "Color supports only edgesIgnoringSafeArea(.all)." }
        return body.ignoresSafeArea()
    }
}

extension RoundedColor: View, Primitive {
    public var body: Group {
        Group([Node(kind: "fill", foreground: color, shape: Outline(kind: .rounded, radius: radius), ordered: true)])
    }
}

extension LinearGradient: View, Primitive {
    public var body: Group {
        guard (2...16).contains(colors.count), startPoint != endPoint else {
            Host.unsupported = "Use 2 to 16 colors and distinct endpoints for a linear gradient."
            return Group([])
        }
        return Group([Node(kind: "fill", gradient: self, ordered: true)])
    }

    @MainActor public func edgesIgnoringSafeArea(_ edges: Edge.Set) -> some View {
        if edges != .all { Host.unsupported = "LinearGradient supports only edgesIgnoringSafeArea(.all)." }
        return body.ignoresSafeArea()
    }
}
