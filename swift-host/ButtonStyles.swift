public struct PrimitiveButtonStyleConfiguration {
    public struct Label: View, Primitive { public let body: Group }
    public let role: ButtonRole?
    public let label: Label
    let action: () -> Void
    /// The button without the style. A built-in style asks for it only when another style calls it.
    let button: @MainActor () -> Group
    @preconcurrency @MainActor public func trigger() { action() }
}

@preconcurrency @MainActor public protocol PrimitiveButtonStyle {
    associatedtype Body: View
    typealias Configuration = PrimitiveButtonStyleConfiguration
    @ViewBuilder func makeBody(configuration: Configuration) -> Body
}

/// The styles that the host draws itself.
protocol BuiltInButtonStyle { var look: ButtonLook? { get } }

public struct DefaultButtonStyle: PrimitiveButtonStyle, BuiltInButtonStyle {
    public nonisolated init() {}
    nonisolated var look: ButtonLook? { nil }
    public func makeBody(configuration: Configuration) -> some View { configuration.button() }
}
public struct BorderedButtonStyle: PrimitiveButtonStyle, BuiltInButtonStyle {
    public nonisolated init() {}
    nonisolated var look: ButtonLook? { .bordered }
    public func makeBody(configuration: Configuration) -> some View { configuration.button().buttonStyle(self) }
}
public struct BorderedProminentButtonStyle: PrimitiveButtonStyle, BuiltInButtonStyle {
    public nonisolated init() {}
    nonisolated var look: ButtonLook? { .borderedProminent }
    public func makeBody(configuration: Configuration) -> some View { configuration.button().buttonStyle(self) }
}
public struct PlainButtonStyle: PrimitiveButtonStyle, BuiltInButtonStyle {
    public nonisolated init() {}
    nonisolated var look: ButtonLook? { .plain }
    public func makeBody(configuration: Configuration) -> some View { configuration.button().buttonStyle(self) }
}
public struct BorderlessButtonStyle: PrimitiveButtonStyle, BuiltInButtonStyle {
    public nonisolated init() {}
    nonisolated var look: ButtonLook? { .borderless }
    public func makeBody(configuration: Configuration) -> some View { configuration.button().buttonStyle(self) }
}

extension PrimitiveButtonStyle where Self == DefaultButtonStyle { public static var automatic: Self { Self() } }
extension PrimitiveButtonStyle where Self == BorderedButtonStyle { public static var bordered: Self { Self() } }
extension PrimitiveButtonStyle where Self == BorderedProminentButtonStyle { public static var borderedProminent: Self { Self() } }
extension PrimitiveButtonStyle where Self == PlainButtonStyle { public static var plain: Self { Self() } }
extension PrimitiveButtonStyle where Self == BorderlessButtonStyle { public static var borderless: Self { Self() } }

// One for each style, so that apps with only these don't link CustomButtonStyles.swift.
extension View {
    public func buttonStyle(_ style: DefaultButtonStyle) -> some View { group.styled(style.look) }
    public func buttonStyle(_ style: BorderedButtonStyle) -> some View { group.styled(style.look) }
    public func buttonStyle(_ style: BorderedProminentButtonStyle) -> some View { group.styled(style.look) }
    public func buttonStyle(_ style: PlainButtonStyle) -> some View { group.styled(style.look) }
    public func buttonStyle(_ style: BorderlessButtonStyle) -> some View { group.styled(style.look) }
}

extension Group {
    func styled(_ look: ButtonLook?) -> Group {
        guard let look else { return withoutButtonMaker }
        return withoutButtonMaker.modify {
            $0.style = $0.style ?? look
            if look == .plain || look == .borderless { $0.ordered = true }
        }.group
    }
}
