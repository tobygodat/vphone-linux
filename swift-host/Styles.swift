import FoundationEssentials

/// Drawn as a flat translucent color, without blur.
public struct Material: Sendable {
    let color: Color
    private init(opacity: Double) {
        color = Color(light: Color(white: 0.97, opacity: opacity), dark: Color(white: 0.15, opacity: opacity))
    }
    public static let ultraThinMaterial = Material(opacity: 0.6)
    public static let thinMaterial = Material(opacity: 0.7)
    public static let regularMaterial = Material(opacity: 0.8)
    public static let thickMaterial = Material(opacity: 0.9)
    public static let ultraThickMaterial = Material(opacity: 0.95)
    public static let bar = Material(opacity: 0.9)
}

extension Material: ShapeStyle { public var _paint: _Paint { .color(color) } }

extension ShapeStyle where Self == Material {
    @_alwaysEmitIntoClient public static var ultraThinMaterial: Material { .ultraThinMaterial }
    @_alwaysEmitIntoClient public static var thinMaterial: Material { .thinMaterial }
    @_alwaysEmitIntoClient public static var regularMaterial: Material { .regularMaterial }
    @_alwaysEmitIntoClient public static var thickMaterial: Material { .thickMaterial }
    @_alwaysEmitIntoClient public static var ultraThickMaterial: Material { .ultraThickMaterial }
    @_alwaysEmitIntoClient public static var bar: Material { .bar }
}

public struct TintShapeStyle: ShapeStyle {
    public init() {}
    public var _paint: _Paint { .json("{\"kind\":\"tint\"}") }
}
public struct BackgroundStyle: ShapeStyle {
    public init() {}
    public var _paint: _Paint { .color(Color(light: .white, dark: .black)) }
}
public struct ForegroundStyle: ShapeStyle {
    public init() {}
    public var _paint: _Paint { .json("{\"kind\":\"level\",\"level\":1}") }
}
public struct SeparatorShapeStyle: ShapeStyle {
    public init() {}
    public var _paint: _Paint { .color(Color(hex: "#3c3c434a|#54545899")) }
}

extension ShapeStyle where Self == TintShapeStyle { public static var tint: Self { Self() } }
extension ShapeStyle where Self == BackgroundStyle { public static var background: Self { Self() } }
extension ShapeStyle where Self == ForegroundStyle { public static var foreground: Self { Self() } }
extension ShapeStyle where Self == SeparatorShapeStyle { public static var separator: Self { Self() } }

public struct AnyShapeStyle: ShapeStyle {
    public let _paint: _Paint
    public init(_ style: some ShapeStyle) { _paint = style._paint }
}

public struct ShadowStyle: Sendable {
    let json: String
    public static func drop(
        color: Color = Color(white: 0, opacity: 0.33), radius: Double, x: Double = 0, y: Double = 0
    ) -> Self { Self(json: "\"shadow\":[\"\(color.rawValue)\",\(radius),\(x),\(y)]") }
}

extension ShapeStyle {
    @_disfavoredOverload public func opacity(_ opacity: Double) -> some ShapeStyle {
        AnyShapeStyle(paint: _paint.adding("\"opacity\":\(min(max(opacity, 0), 1))"))
    }
    public func shadow(_ style: ShadowStyle) -> some ShapeStyle { AnyShapeStyle(paint: _paint.adding(style.json)) }
}

private extension AnyShapeStyle {
    init(paint: _Paint) { _paint = paint }
}

extension View {
    public func foregroundStyle(_ primary: some ShapeStyle, _ secondary: some ShapeStyle) -> some View {
        let paint = primary._paint.adding("\"levels\":[\(secondary._paint.json)]")
        return modify { $0.style(paint) }
    }

    public func foregroundStyle(
        _ primary: some ShapeStyle, _ secondary: some ShapeStyle, _ tertiary: some ShapeStyle
    ) -> some View {
        let paint = primary._paint.adding("\"levels\":[\(secondary._paint.json),\(tertiary._paint.json)]")
        return modify { $0.style(paint) }
    }

    public func background(_ style: some ShapeStyle, in shape: some Shape) -> some View {
        background(alignment: .center) { shape.fill(style) }
    }
    public func background(in shape: some Shape) -> some View { background(BackgroundStyle(), in: shape) }
    /// Like SwiftUI, a style without a shape also fills the safe area that the view touches. A gradient keeps its size, and its last
    /// colors go on.
    public func background(_ style: some ShapeStyle, ignoresSafeAreaEdges edges: Edge.Set = .all) -> some View {
        background(alignment: .center) { if edges.isEmpty { Rectangle().fill(style) } else { Rectangle().fill(style).modify { $0.order(.effect("[\"safeArea\",\"kept\"" + edges.names.sorted().map { ",\"\($0)\"" }.joined() + "]")) } } }
    }
    public func background(ignoresSafeAreaEdges edges: Edge.Set = .all) -> some View { background(BackgroundStyle(), ignoresSafeAreaEdges: edges) }
}

// Not in Paint.swift, which every app links.
extension ShapeStyle {
    public var secondary: some ShapeStyle { opacity(0.5) }
    public var tertiary: some ShapeStyle { opacity(0.25) }
    public var quaternary: some ShapeStyle { opacity(0.18) }
    public var quinary: some ShapeStyle { opacity(0.18) }
}
