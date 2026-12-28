/// How a view's colors mix with what is drawn behind it.
public enum BlendMode: String, Hashable, Sendable {
    case normal, multiply, screen, overlay, darken, lighten, colorDodge = "color-dodge", colorBurn = "color-burn", softLight = "soft-light"
    case hardLight = "hard-light", difference, exclusion, hue, saturation, color, luminosity, sourceAtop, destinationOver, destinationOut
    case plusDarker, plusLighter = "plus-lighter"
}

extension View {
    public func blendMode(_ blendMode: BlendMode) -> some View {
        switch blendMode {
        case .destinationOver, .destinationOut:
            Host.unsupported = "The host can't draw blendMode(.\(blendMode))."
            return group
        // What is behind is opaque nearly always, and then these two are the same.
        case .normal, .sourceAtop: return group
        // A browser has no such mode. This one is the same over white and for black, and a little lighter between.
        case .plusDarker: return effect("blend", [], ",\"multiply\"")
        default: return effect("blend", [], ",\"\(blendMode.rawValue)\"")
        }
    }

    /// Draws the views in it as one picture first, so that effects outside apply once and blending stays inside.
    public func compositingGroup() -> some View { effect("group", []) }
}

public struct ButtonBorderShape: InsettableShape, Primitive, Hashable, Sendable {
    fileprivate let name: String
    fileprivate var radius: Double?
    public static let automatic = Self(name: "capsule"), capsule = Self(name: "capsule"), circle = Self(name: "circle")
    public static let roundedRectangle = Self(name: "rounded")
    public static func roundedRectangle(radius: Double) -> Self { Self(name: "rounded", radius: radius) }

    nonisolated public var _look: _Look {
        switch name {
        case "circle": Circle()._look
        case "rounded": RoundedRectangle(cornerRadius: radius ?? 8)._look
        default: Capsule()._look
        }
    }
    nonisolated public func path(in rect: CGRect) -> Path { _look.path(in: rect) }
    nonisolated public func inset(by amount: CGFloat) -> EditedShape { _look.inset(by: amount) }
}
extension Shape where Self == ButtonBorderShape { public static var buttonBorder: ButtonBorderShape { .automatic } }

extension View {
    /// Changes the bordered buttons in the view.
    public func buttonBorderShape(_ shape: ButtonBorderShape) -> some View {
        modify {
            $0.text.set("buttonShape", "\"\(shape.name)\"")
            if let radius = shape.radius { $0.text.set("buttonRadius", "\(min(max(radius, 0), 100_000))") }
        }
    }
}
