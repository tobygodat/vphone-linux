@_spi(Vphone) import UIKitWebCore
import WebFoundation

@MainActor
enum BarColors {
    private static func value<Bar: UIView, Value>(_ path: KeyPath<Bar, Value>) -> Value? {
        _UIAppearanceRegistry.shared.recordedValue(for: Bar.self, keyPath: path, containers: []) as? Value
    }

    private static func optional<Bar: UIView, Value>(_ path: KeyPath<Bar, Value?>) -> Value? {
        value(path) ?? nil
    }

    private static func color(_ uiColor: UIColor?) -> Color? {
        uiColor.map { Color(storage: .dynamic(light: $0.light, dark: $0.dark)) }
    }

    static func background(_ bar: ToolbarPlacement) -> AnyShapeStyle? {
        let fill: UIColor?
        switch bar {
        case .navigationBar:
            fill = value(\UINavigationBar.standardAppearance)?.backgroundColor ?? optional(\UINavigationBar.barTintColor)
        case .tabBar:
            fill = value(\UITabBar.standardAppearance)?.backgroundColor ?? optional(\UITabBar.barTintColor)
        default:
            return nil
        }
        return color(fill).map { AnyShapeStyle($0) }
    }

    static func title(large: Bool) -> Color? {
        let appearance = value(\UINavigationBar.standardAppearance)
        let attributes = large ? appearance?.largeTitleTextAttributes : appearance?.titleTextAttributes
        let direct = large ? optional(\UINavigationBar.largeTitleTextAttributes) : optional(\UINavigationBar.titleTextAttributes)
        return color((attributes?[.foregroundColor] ?? direct?[.foregroundColor]) as? UIColor)
    }

    static var tint: Color? { color(optional(\UINavigationBar.tintColor)) }

    static var transparentTabBackground: Bool {
        guard let color = value(\UITabBar.standardAppearance)?.backgroundColor else { return false }
        return color.light.alpha == 0 && color.dark.alpha == 0
    }

    static func tab(selected: Bool, tint: Color?) -> (icon: Color, title: Color) {
        let style = value(\UITabBar.standardAppearance)?.stackedLayoutAppearance
        let state = selected ? style?.selected : style?.normal
        let fallback = selected ? (tint ?? color(optional(\UITabBar.tintColor)) ?? .accentColor)
                                : (color(optional(\UITabBar.unselectedItemTintColor)) ?? .primary)
        return (color(state?.iconColor) ?? fallback,
                color(state?.titleTextAttributes[.foregroundColor] as? UIColor) ?? fallback)
    }
}
