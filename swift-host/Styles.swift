import FoundationEssentials

/// Drawn in the color that it gives to what is behind it, without blur. Where that is unknown, it is a translucent color.
public struct Material: Sendable {
    let color: Color
    fileprivate let name: String
    private init(_ name: String, opacity: Double) {
        self.name = name
        color = Color(light: Color(white: 0.97, opacity: opacity), dark: Color(white: 0.15, opacity: opacity))
    }
    public static let ultraThinMaterial = Material("ultraThin", opacity: 0.6)
    public static let thinMaterial = Material("thin", opacity: 0.7)
    public static let regularMaterial = Material("regular", opacity: 0.8)
    public static let thickMaterial = Material("thick", opacity: 0.9)
    public static let ultraThickMaterial = Material("thick", opacity: 0.95)
    public static let bar = Material("bar", opacity: 0.9)
}

extension Material: ShapeStyle {
    public var _paint: _Paint { .json("{\"kind\":\"material\",\"material\":\"\(name)\",\"color\":\"\(color.rawValue)\"}") }
}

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
    public var _paint: _Paint { .color(Color(hex: "background")) }
}
public struct ForegroundStyle: ShapeStyle {
    public init() {}
    public var _paint: _Paint { .json("{\"kind\":\"level\",\"level\":1}") }
}
public struct SeparatorShapeStyle: ShapeStyle {
    public init() {}
    public var _paint: _Paint { .color(Color(hex: "#3c3c434a|#54545899")) }
}

/// The system's grays for the insides of controls. They are translucent, so what is behind shows through.
public struct FillShapeStyle: ShapeStyle {
    private let hex: String
    public init() { hex = "#78788033|#7878805c" }
    private init(_ hex: String) { self.hex = hex }
    public var secondary: Self { Self("#78788029|#78788052") }
    public var tertiary: Self { Self("#7676801f|#7676803d") }
    public var quaternary: Self { Self("#74748014|#7676802e") }
    public var _paint: _Paint { .color(Color(hex: hex)) }
}

/// The style of the place it is used in, with a shadow: the background's in `.background`, and the foreground's elsewhere.
public struct ShadowShapeStyle: ShapeStyle {
    let shadow: ShadowStyle
    public var _paint: _Paint { ForegroundStyle().shadow(shadow)._paint }
}

extension ShapeStyle where Self == FillShapeStyle { public static var fill: Self { Self() } }
extension ShapeStyle where Self == ShadowShapeStyle { public static func shadow(_ style: ShadowStyle) -> Self { Self(shadow: style) } }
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
        background(alignment: .center) { style.filling(edges) }
    }
    public func background(ignoresSafeAreaEdges edges: Edge.Set = .all) -> some View { background(BackgroundStyle(), ignoresSafeAreaEdges: edges) }
    public func background(_ style: ShadowShapeStyle) -> some View { background(BackgroundStyle().shadow(style.shadow)) }
    public func background(_ style: ShadowShapeStyle, in shape: some Shape) -> some View { background(BackgroundStyle().shadow(style.shadow), in: shape) }
}

extension View {
    /// What `.background` means inside this view. The inner style wins.
    public func backgroundStyle(_ style: some ShapeStyle) -> some View {
        let paint = style._paint.json
        return modify { $0.order(.effect("[\"back\",\(paint)]")) }
    }
}

// Not in Paint.swift, which every app links.
extension ShapeStyle {
    public var secondary: some ShapeStyle { opacity(0.5) }
    public var tertiary: some ShapeStyle { opacity(0.25) }
    public var quaternary: some ShapeStyle { opacity(0.18) }
    public var quinary: some ShapeStyle { opacity(0.18) }
}

extension ShapeStyle {
    /// Fills a view, and the safe area at the edges that it touches.
    @MainActor func filling(_ edges: Edge.Set) -> Group {
        let fill = Rectangle().fill(self).group
        let names = edges.names.sorted().map { ",\"\($0)\"" }.joined()
        return edges.isEmpty ? fill : fill.modify { $0.order(.effect("[\"safeArea\",\"kept\"\(names)]")) }
    }
}
