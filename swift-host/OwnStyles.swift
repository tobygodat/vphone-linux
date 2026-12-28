extension ShapeStyle {
    /// An app's own style, with the values around the view whose body made it. The view runs again when they change. If the
    /// style gives colors, it is asked for both color schemes, like any other color.
    public var _paint: _Paint {
        MainActor.assumeIsolated {
            var values = Reading.record?.readEnvironment() ?? EnvironmentValues()
            let here = resolve(in: values)._paint, scheme = values.colorScheme
            values.colorScheme = scheme == .light ? .dark : .light
            guard case .color(let color) = here, case .color(let other) = resolve(in: values)._paint else { return here }
            let (light, dark) = scheme == .light ? (color, other) : (other, color)
            return .color(Color(light: light.shades?.light ?? light, dark: dark.shades?.dark ?? dark))
        }
    }
}
