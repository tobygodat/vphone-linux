import FoundationEssentials

/// How a style is drawn. A color keeps the drawing that older screens have. Anything else is written as JSON for `layout.py`.
public enum _Paint: Sendable {
    case color(Color)
    case json(String)

    var json: String {
        switch self {
        case .color(let color): "{\"kind\":\"color\",\"color\":\"\(color.rawValue)\"}"
        case .json(let json): json
        }
    }

    /// The same paint with one more key.
    func adding(_ entry: String) -> _Paint { .json(json.dropLast() + "," + entry + "}") }
}

public protocol ShapeStyle: Sendable {
    var _paint: _Paint { get }
}

extension Color: ShapeStyle { public var _paint: _Paint { .color(self) } }
extension Material: ShapeStyle { public var _paint: _Paint { .color(color) } }

extension ShapeStyle where Self == Color {
    @_alwaysEmitIntoClient public static var red: Color { .red }
    @_alwaysEmitIntoClient public static var orange: Color { .orange }
    @_alwaysEmitIntoClient public static var yellow: Color { .yellow }
    @_alwaysEmitIntoClient public static var green: Color { .green }
    @_alwaysEmitIntoClient public static var mint: Color { .mint }
    @_alwaysEmitIntoClient public static var teal: Color { .teal }
    @_alwaysEmitIntoClient public static var cyan: Color { .cyan }
    @_alwaysEmitIntoClient public static var blue: Color { .blue }
    @_alwaysEmitIntoClient public static var indigo: Color { .indigo }
    @_alwaysEmitIntoClient public static var purple: Color { .purple }
    @_alwaysEmitIntoClient public static var pink: Color { .pink }
    @_alwaysEmitIntoClient public static var brown: Color { .brown }
    @_alwaysEmitIntoClient public static var white: Color { .white }
    @_alwaysEmitIntoClient public static var gray: Color { .gray }
    @_alwaysEmitIntoClient public static var black: Color { .black }
    @_alwaysEmitIntoClient public static var clear: Color { .clear }
    @_alwaysEmitIntoClient public static var accentColor: Color { .accentColor }
}

extension ShapeStyle where Self == Material {
    @_alwaysEmitIntoClient public static var ultraThinMaterial: Material { .ultraThinMaterial }
    @_alwaysEmitIntoClient public static var thinMaterial: Material { .thinMaterial }
    @_alwaysEmitIntoClient public static var regularMaterial: Material { .regularMaterial }
    @_alwaysEmitIntoClient public static var thickMaterial: Material { .thickMaterial }
    @_alwaysEmitIntoClient public static var ultraThickMaterial: Material { .ultraThickMaterial }
    @_alwaysEmitIntoClient public static var bar: Material { .bar }
}

/// A fainter form of the style around it: `.secondary` in a red stack is a faint red, and `Color.secondary` is gray.
public struct HierarchicalShapeStyle: ShapeStyle {
    let level: Int
    init(level: Int) { self.level = level }
    public static let primary = Self(level: 1)
    public static let secondary = Self(level: 2)
    public static let tertiary = Self(level: 3)
    public static let quaternary = Self(level: 4)
    public static let quinary = Self(level: 5)
    public var _paint: _Paint { .json("{\"kind\":\"level\",\"level\":\(level)}") }
}

extension ShapeStyle where Self == HierarchicalShapeStyle {
    public static var primary: Self { .primary }
    public static var secondary: Self { .secondary }
    public static var tertiary: Self { .tertiary }
    public static var quaternary: Self { .quaternary }
    public static var quinary: Self { .quinary }
}

public struct TintShapeStyle: ShapeStyle {
    public init() {}
    public var _paint: _Paint { .json("{\"kind\":\"tint\"}") }
}
public struct BackgroundStyle: ShapeStyle {
    public init() {}
    public var _paint: _Paint { .color(.white) }
}
public struct ForegroundStyle: ShapeStyle {
    public init() {}
    public var _paint: _Paint { .json("{\"kind\":\"level\",\"level\":1}") }
}
public struct SeparatorShapeStyle: ShapeStyle {
    public init() {}
    public var _paint: _Paint { .color(Color(.separator)) }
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

extension Node {
    /// Paints this node and what is in it, unless something inside already chose a style.
    mutating func style(_ paint: _Paint) {
        guard foreground == nil, self.paint == nil else { return }
        switch paint {
        case .color(let color): foreground = color
        case .json(let json):
            self.paint = json
            ordered = true
        }
    }
}

extension View {
    public func foregroundStyle(_ style: some ShapeStyle) -> some View {
        let paint = style._paint
        return modify { $0.style(paint) }
    }

    /// The older drawing has one shade for each of these two, and the ordered layout derives them from the style around.
    public func foregroundStyle(_ style: HierarchicalShapeStyle) -> some View {
        let paint = style._paint.json
        return modify {
            guard $0.foreground == nil, $0.paint == nil else { return }
            $0.paint = paint
            if style.level > 2 { $0.ordered = true } else { $0.foreground = style.level == 1 ? .primary : .secondary }
        }
    }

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
    public func background(_ style: some ShapeStyle) -> some View {
        background(alignment: .center) { Rectangle().fill(style) }
    }
}
