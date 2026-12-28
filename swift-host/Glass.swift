import FoundationEssentials

/// Drawn in the color that it gives to what is behind it, as bars are. It doesn't bend or blur what is behind it.
public struct Glass: Equatable, Sendable {
    fileprivate var name: String?
    fileprivate var tint: Color?
    /// Drawn where the color behind it is unknown.
    fileprivate var plain = Color(light: Color(white: 0.99), dark: Color(white: 0.125))

    public static let regular = Glass(name: "glass")
    public static let clear = Glass(name: "clear", plain: Color(light: Color(white: 1, opacity: 0.3), dark: Color(white: 0.3, opacity: 0.4)))
    public static let identity = Glass(name: nil)

    public func tint(_ color: Color?) -> Glass {
        var glass = self
        glass.tint = color
        return glass
    }
    /// Its answer to a touch is an animation, which a screen at rest doesn't show.
    public func interactive(_ isEnabled: Bool = true) -> Glass { self }
}

private struct GlassStyle: ShapeStyle {
    let name: String, glass: Glass
    /// Follows `.tint` of the views around it.
    var takesTint = false
    var _paint: _Paint {
        let tint = takesTint ? ",\"tint\":\"tint\"" : glass.tint.map { ",\"tint\":\"\($0.rawValue)\"" } ?? ""
        return .json("{\"kind\":\"material\",\"material\":\"\(name)\",\"color\":\"\(glass.plain.rawValue)\"\(tint)}")
    }
}

extension View {
    public func glassEffect(_ glass: Glass = .regular, in shape: some Shape = Capsule()) -> some View {
        guard let name = glass.name else { return group }
        return background(alignment: .center) { shape.fill(GlassStyle(name: name, glass: glass)) }.group
    }
    public func glassEffectID(_ id: (some Hashable & Sendable)?, in namespace: Namespace.ID) -> some View { self }
    public func glassEffectUnion(id: (some Hashable & Sendable)?, namespace: Namespace.ID) -> some View { self }
    public func glassEffectTransition(_ transition: GlassEffectTransition) -> some View { self }
}

public struct GlassEffectTransition: Sendable {
    public static let identity = Self(), matchedGeometry = Self(), materialize = Self()
}

/// Glass shapes stay apart in it, however close they are.
public struct GlassEffectContainer: View, Primitive {
    public let body: Group
    public init(spacing: Double? = nil, @ViewBuilder content: () -> Group) { body = content() }
}

public struct GlassButtonStyle: PrimitiveButtonStyle {
    private let glass: Glass
    public nonisolated init() { glass = .regular }
    public nonisolated init(_ glass: Glass) { self.glass = glass }
    public func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role, action: configuration.trigger) {
            configuration.label.padding(.horizontal, 12).padding(.vertical, 7).glassEffect(glass)
        }.buttonStyle(.plain)
    }
}
public struct GlassProminentButtonStyle: PrimitiveButtonStyle {
    public nonisolated init() {}
    public func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role, action: configuration.trigger) {
            configuration.label.foregroundStyle(.white).padding(.horizontal, 12).padding(.vertical, 7)
                .background { Capsule().fill(GlassStyle(name: "glass", glass: .regular, takesTint: true)) }
        }.buttonStyle(.plain)
    }
}
extension PrimitiveButtonStyle where Self == GlassButtonStyle {
    public static var glass: Self { Self() }
    public static func glass(_ glass: Glass) -> Self { Self(glass) }
}
extension PrimitiveButtonStyle where Self == GlassProminentButtonStyle { public static var glassProminent: Self { Self() } }
