public struct MenuStyleConfiguration {
    public struct Label: View, Primitive { public let body: Group }
    public struct Content: View, Primitive { public let body: Group }
    public let label: Label
    public let content: Content
    let primary: (() -> Void)?
}

@preconcurrency @MainActor public protocol MenuStyle {
    associatedtype Body: View
    typealias Configuration = MenuStyleConfiguration
    @ViewBuilder func makeBody(configuration: Configuration) -> Body
}

extension Menu {
    /// The menu that a style changes. The style around it draws it, if there is one.
    public init(_ configuration: MenuStyleConfiguration) {
        self.init(label: configuration.label.body, items: configuration.content.body, primary: configuration.primary)
    }
}

/// The app's own style is a view of its own, so its @State and @Environment belong to each menu.
private struct StyledMenu<Style: MenuStyle>: View {
    let style: Style
    let configuration: MenuStyleConfiguration
    var body: Group { style.makeBody(configuration: configuration).group }
}

extension View {
    public func menuStyle<Style: MenuStyle>(_ style: Style) -> some View {
        let style = Inputs.fresh(style)
        return group.environment { values in
            let outer = values.menuMaker
            values.menuMaker = MenuMaker { label, items, primary in
                let parts = MenuStyleConfiguration(label: .init(body: label), content: .init(body: items), primary: primary)
                return StyledMenu(style: style, configuration: parts).group.environment { $0.menuMaker = outer }
            }
        }
    }
    /// An iPhone draws no sign beside a menu.
    public func menuIndicator(_ visibility: Visibility) -> some View { self }
}

public struct DefaultMenuStyle: MenuStyle {
    public nonisolated init() {}
    public func makeBody(configuration: Configuration) -> some View { Menu(configuration) }
}
/// A menu looks like a button in the style around it, which it does without this style, too.
public struct ButtonMenuStyle: MenuStyle {
    public nonisolated init() {}
    public func makeBody(configuration: Configuration) -> some View { Menu(configuration) }
}
public struct BorderlessButtonMenuStyle: MenuStyle {
    public nonisolated init() {}
    public func makeBody(configuration: Configuration) -> some View { Menu(configuration).buttonStyle(.borderless) }
}

extension MenuStyle where Self == DefaultMenuStyle { public static var automatic: Self { Self() } }
extension MenuStyle where Self == ButtonMenuStyle { public static var button: Self { Self() } }
extension MenuStyle where Self == BorderlessButtonMenuStyle { public static var borderlessButton: Self { Self() } }
