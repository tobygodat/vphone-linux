/// The parts of a button that a style arranges.
public struct ButtonStyleConfiguration {
    public struct Label: View, Primitive { public let body: Group }
    public let role: ButtonRole?
    public let label: Label
    /// Always false. A check taps at once, so no screen shows a button held down.
    public let isPressed: Bool
}

public struct PrimitiveButtonStyleConfiguration {
    public struct Label: View, Primitive { public let body: Group }
    public let role: ButtonRole?
    public let label: Label
    let action: () -> Void
    @preconcurrency @MainActor public func trigger() { action() }
}

@preconcurrency @MainActor public protocol ButtonStyle {
    associatedtype Body: View
    typealias Configuration = ButtonStyleConfiguration
    @ViewBuilder func makeBody(configuration: Configuration) -> Body
}

@preconcurrency @MainActor public protocol PrimitiveButtonStyle {
    associatedtype Body: View
    typealias Configuration = PrimitiveButtonStyleConfiguration
    @ViewBuilder func makeBody(configuration: Configuration) -> Body
}

/// The styles that the host draws itself.
protocol BuiltInButtonStyle { var look: ButtonLook? { get } }
enum ButtonLook: String { case bordered, borderedProminent, plain, borderless }

public struct DefaultButtonStyle: PrimitiveButtonStyle, BuiltInButtonStyle {
    public nonisolated init() {}
    nonisolated var look: ButtonLook? { nil }
    public func makeBody(configuration: Configuration) -> some View { Button(configuration) }
}
public struct BorderedButtonStyle: PrimitiveButtonStyle, BuiltInButtonStyle {
    public nonisolated init() {}
    nonisolated var look: ButtonLook? { .bordered }
    public func makeBody(configuration: Configuration) -> some View { Button(configuration).buttonStyle(self) }
}
public struct BorderedProminentButtonStyle: PrimitiveButtonStyle, BuiltInButtonStyle {
    public nonisolated init() {}
    nonisolated var look: ButtonLook? { .borderedProminent }
    public func makeBody(configuration: Configuration) -> some View { Button(configuration).buttonStyle(self) }
}
public struct PlainButtonStyle: PrimitiveButtonStyle, BuiltInButtonStyle {
    public nonisolated init() {}
    nonisolated var look: ButtonLook? { .plain }
    public func makeBody(configuration: Configuration) -> some View { Button(configuration).buttonStyle(self) }
}
public struct BorderlessButtonStyle: PrimitiveButtonStyle, BuiltInButtonStyle {
    public nonisolated init() {}
    nonisolated var look: ButtonLook? { .borderless }
    public func makeBody(configuration: Configuration) -> some View { Button(configuration).buttonStyle(self) }
}

extension PrimitiveButtonStyle where Self == DefaultButtonStyle { public static var automatic: Self { Self() } }
extension PrimitiveButtonStyle where Self == BorderedButtonStyle { public static var bordered: Self { Self() } }
extension PrimitiveButtonStyle where Self == BorderedProminentButtonStyle { public static var borderedProminent: Self { Self() } }
extension PrimitiveButtonStyle where Self == PlainButtonStyle { public static var plain: Self { Self() } }
extension PrimitiveButtonStyle where Self == BorderlessButtonStyle { public static var borderless: Self { Self() } }

/// Turns a button's parts into its views. An object, so that views inside are skipped while it stays the same.
@MainActor final class ButtonMaker {
    let make: (_ role: ButtonRole?, _ label: Group, _ isLink: Bool, _ action: @escaping () -> Void) -> Group
    init(_ make: @escaping (_ role: ButtonRole?, _ label: Group, _ isLink: Bool, _ action: @escaping () -> Void) -> Group) { self.make = make }
}

/// A style is a view of its own, so its @State and @Environment belong to each button.
private struct Styled<Style: ButtonStyle>: View {
    let style: Style
    let configuration: ButtonStyleConfiguration
    var body: Group { style.makeBody(configuration: configuration).group }
}
private struct PrimitiveStyled<Style: PrimitiveButtonStyle>: View {
    let style: Style
    let configuration: PrimitiveButtonStyleConfiguration
    var body: Group { style.makeBody(configuration: configuration).group }
}

extension Button {
    public init(_ configuration: PrimitiveButtonStyleConfiguration) {
        self.init(role: configuration.role, action: configuration.action) { configuration.label }
    }

    /// The button in the style around it.
    static func styled(role: ButtonRole?, label: Group, isLink: Bool = false, action: @escaping () -> Void) -> Group {
        Group { tree in
            if let maker = tree.environment.buttonMaker { return tree.render(maker.make(role, label, isLink, action)) }
            return tree.render(label.control("button", navigationLink: isLink, tap: action)).map { node in
                var node = node
                node.role = role
                if role == .destructive { node.tint = node.tint ?? .red }
                return node
            }
        }
    }
}

extension Group {
    /// Keeps the place of the views inside, so that `--hot` can load an edit that adds a built-in style.
    var withoutButtonMaker: Group {
        guard case .deferred = content else { return self }
        return Group { tree in
            var values = tree.environment
            guard values.buttonMaker != nil else { return tree.render(self) }
            values.buttonMaker = nil
            return tree.with(values) { tree.render(self) }
        }
    }
}

extension View {
    public func buttonStyle<Style: ButtonStyle>(_ style: Style) -> some View {
        let maker = ButtonMaker { role, label, isLink, action in
            let configuration = ButtonStyleConfiguration(role: role, label: .init(body: label), isPressed: false)
            let content = Styled(style: Inputs.fresh(style), configuration: configuration).group.environment { $0.buttonMaker = nil }
            return content.control("button", navigationLink: isLink, tap: action).modify {
                $0.role = role
                $0.style = .plain
                $0.ordered = true
            }
        }
        return group.environment { $0.buttonMaker = maker }
    }

    public func buttonStyle<Style: PrimitiveButtonStyle>(_ style: Style) -> some View {
        if let look = (style as? BuiltInButtonStyle)?.look {
            return group.withoutButtonMaker.modify {
                $0.style = $0.style ?? look
                if look == .plain || look == .borderless { $0.ordered = true }
            }
        }
        if style is BuiltInButtonStyle { return group.withoutButtonMaker }
        let maker = ButtonMaker { role, label, _, action in
            PrimitiveStyled(style: Inputs.fresh(style), configuration: .init(role: role, label: .init(body: label), action: action)).group
                .environment { $0.buttonMaker = nil }.map { nodes in
                    // Accessibility sees one button, whatever else the style puts next to it.
                    let taps = nodes.flatMap { $0.taps }
                    guard taps.count == 1, var button = Node.control("button", holding: nodes, isWhole: true) else { return nodes }
                    (button.tap, button.role, button.style, button.labelSteps) = (taps[0], role, .plain, 0)
                    return [button]
                }
        }
        return group.environment { $0.buttonMaker = maker }
    }
}
