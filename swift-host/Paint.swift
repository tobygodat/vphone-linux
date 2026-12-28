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
    /// What an app's own style resolves to. Apple calls it `Resolved`, which is another type in `Color`.
    associatedtype _Resolved: ShapeStyle = Never
    func resolve(in environment: EnvironmentValues) -> _Resolved
    var _paint: _Paint { get }
}
extension Never: ShapeStyle { public var _paint: _Paint { fatalError() } }
extension ShapeStyle where _Resolved == Never {
    public func resolve(in environment: EnvironmentValues) -> Never { fatalError("The host's own styles have no resolve(in:).") }
}

extension Color: ShapeStyle {
    public typealias _Resolved = Never
    public var _paint: _Paint { .color(self) }
}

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

extension Node {
    /// Paints this node and what is in it, unless something inside already chose a style.
    mutating func style(_ paint: _Paint) {
        changeLayers { $0.style(paint) }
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
        let (paint, level) = (style._paint.json, style.level)
        func shade(_ node: inout Node) {
            node.changeLayers(shade)
            guard node.foreground == nil, node.paint == nil else { return }
            node.paint = paint
            if level > 2 { node.ordered = true } else { node.foreground = level == 1 ? .primary : .secondary }
        }
        return modify(shade)
    }
}
