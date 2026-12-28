/// The parts of a button that a style arranges.
public struct ButtonStyleConfiguration {
    public struct Label: View, Primitive { public let body: Group }
    public let role: ButtonRole?
    public let label: Label
    /// Always false. A check taps at once, so no screen shows a button held down.
    public let isPressed: Bool
}

@preconcurrency @MainActor public protocol ButtonStyle {
    associatedtype Body: View
    typealias Configuration = ButtonStyleConfiguration
    @ViewBuilder func makeBody(configuration: Configuration) -> Body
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
        self.init(body: configuration.button())
    }
}

extension View {
    public func buttonStyle<Style: ButtonStyle>(_ style: Style) -> some View {
        let maker = ButtonMaker { role, label, isLink, action in
            let configuration = ButtonStyleConfiguration(role: role, label: .init(body: label), isPressed: false)
            let content = Styled(style: Inputs.fresh(style), configuration: configuration).group.environment { $0.buttonMaker = nil }
            return content.control("button", .anyViews, navigationLink: isLink, tap: action).modify {
                $0.role = role
                $0.style = .plain
                $0.isStyled = true
                $0.ordered = true
            }
        }
        return group.environment { $0.buttonMaker = maker }
    }

    public func buttonStyle<Style: PrimitiveButtonStyle>(_ style: Style) -> some View {
        if let style = style as? BuiltInButtonStyle { return group.styled(style.look) }
        let maker = ButtonMaker { role, label, _, action in
            let configuration = PrimitiveButtonStyleConfiguration(role: role, label: .init(body: label), action: action) {
                Button.styled(role: role, label: label, .anyViews, action: action)
            }
            return PrimitiveStyled(style: Inputs.fresh(style), configuration: configuration).group
                .environment { $0.buttonMaker = nil }.map { nodes in
                    // Accessibility sees one button, whatever else the style puts next to it.
                    let taps = nodes.flatMap { $0.taps }
                    guard taps.count == 1, var button = Node.control("button", holding: nodes, isWhole: true) else { return nodes }
                    (button.tap, button.role, button.style, button.isStyled, button.labelSteps) = (taps[0], role, .plain, true, 0)
                    return [button]
                }
        }
        return group.environment { $0.buttonMaker = maker }
    }
}
