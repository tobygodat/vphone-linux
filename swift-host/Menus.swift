/// Turns a menu's parts into its views. Without a `menuStyle`, apps don't link that code.
@MainActor final class MenuMaker {
    let make: (_ label: Group, _ items: Group, _ primary: (() -> Void)?) -> Group
    init(_ make: @escaping (_ label: Group, _ items: Group, _ primary: (() -> Void)?) -> Group) { self.make = make }
}

/// A button that shows its items over the screen. Tapping one closes the menu, and `vphone.dismiss` closes it without a choice.
public struct Menu: View {
    @State private var isOpen = false
    private let label: Group
    private let items: Group
    private let primary: (() -> Void)?

    init(label: Group, items: Group, primary: (() -> Void)?) { (self.label, self.items, self.primary) = (label, items, primary) }

    public init(@ViewBuilder content: () -> Group, @ViewBuilder label: () -> Group) {
        (items, self.label, primary) = (content(), label(), nil)
    }
    /// A tap runs the action. Apple shows the items after a long press, which checks can't do.
    public init(@ViewBuilder content: () -> Group, @ViewBuilder label: () -> Group, primaryAction: @escaping () -> Void) {
        (items, self.label, primary) = (content(), label(), primaryAction)
    }
    @_disfavoredOverload public init(_ title: some StringProtocol, @ViewBuilder content: () -> Group) {
        self.init(content: content) { Text(String(title)) }
    }
    @_disfavoredOverload public init(_ title: some StringProtocol, @ViewBuilder content: () -> Group, primaryAction: @escaping () -> Void) {
        self.init(content: content, label: { Text(String(title)) }, primaryAction: primaryAction)
    }
    @_disfavoredOverload public init(_ title: some StringProtocol, systemImage: String, @ViewBuilder content: () -> Group) {
        self.init(content: content) { Label(title, systemImage: systemImage) }
    }

    public var body: Group {
        Group { tree in
            if let maker = tree.environment.menuMaker { return tree.render(maker.make(label, items, primary)) }
            // A menu inside another closes with it.
            let outer = tree.environment.menu
            let close = { @MainActor in
                isOpen = false
                outer?.close()
            }
            let menu = OpenMenu(close: close)
            let button = Button.styled(role: nil, label: label, .anyViews) { if let primary { primary() } else { isOpen = true } }
            let content = Group { tree in Self.items(of: tree.render(items), close: close) }
                .environment { ($0.menu, $0.menuMaker, $0.buttonMaker) = (menu, nil, nil) }
            let nodes = tree.present(over: button, .menu, id: isOpen ? true : nil, close: close, content: content)
            guard outer != nil else { return nodes }
            return nodes.map { node in
                var node = node
                node.opensMenu = true
                return node
            }
        }
    }

    private static func items(of nodes: [Node], close: @escaping @MainActor () -> Void) -> [Node] {
        nodes.flatMap { node -> [Node] in
            var node = node
            switch node.kind {
            case "button", "toggle":
                if node.kind == "toggle" { (node.kind, node.isSelected) = ("button", node.value == "on") }
                if node.isSelected { node.value = "selected" } else if node.value == "off" || node.value == "on" { node.value = nil }
                node.style = nil
                if node.opensMenu { return [node] }
                let action = node.tap
                node.tap = {
                    close()
                    action?()
                }
                return [node]
            case "column" where node.isSection:
                var inside = items(of: node.children ?? [], close: close)
                for index in inside.indices where inside[index].kind == "text" { inside[index].font = .footnote }
                return [Node(kind: "divider")] + inside + [Node(kind: "divider")]
            case "row", "column": return items(of: node.children ?? [], close: close)
            case "text", "divider": return [node]
            default:
                Host.unsupported = "A Menu shows only buttons, toggles, pickers, texts, sections, dividers and menus."
                return []
            }
        }
    }
}
