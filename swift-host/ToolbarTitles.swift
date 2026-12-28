/// Turns an inline title into a button that opens a menu. A large title stays plain text, as recorded on iOS.
public struct ToolbarTitleMenu: ToolbarContent {
    public let body: ToolbarItems
    public init() { body = ToolbarItems(items: []) }
    public init(@ViewBuilder content: () -> Group) {
        let menu = Menu(content: content) { Text("Title") }.group
        body = ToolbarItems(items: [.init(placement: .automatic, content: Group { tree in
            let button = tree.render(menu)
            tree.reports.bars.append(BarItem(placement: .background, nodes: [], search: { _, items, layout in Self.adding(button, to: layout(items)) }))
            return []
        })])
    }

    private static func adding(_ button: [Node], to screen: Node) -> Node {
        guard let children = screen.children, !children.isEmpty else { return screen }
        var screen = screen
        if screen.navigationBar == nil {
            screen.children![0] = adding(button, to: children[0])
        } else if let index = children[0].children?.firstIndex(where: { $0.kind == "text" && $0.font == .headline }), var button = button.first {
            let title = children[0].children![index].title ?? ""
            (button.title, button.label, button.font, button.foreground) = (title, "\(title), Actions Menu", .headline, .primary)
            var place = Node(kind: "row", children: [button])
            place.slot = "title"
            screen.children![0].children![index] = place
            screen.ordered = true
        }
        return screen
    }
}

public struct ToolbarRole: Hashable, Sendable {
    private let name: Int
    public static let automatic = Self(name: 0), navigationStack = Self(name: 1), browser = Self(name: 2), editor = Self(name: 3)
}

public struct ListItemTint: Sendable {
    fileprivate let color: Color?
    public static func fixed(_ tint: Color) -> Self { Self(color: tint) }
    public static func preferred(_ tint: Color) -> Self { Self(color: tint) }
    public static let monochrome = Self(color: .primary)
}

extension View {
    public func toolbarTitleMenu(@ViewBuilder content: () -> Group) -> some View {
        let menu = ToolbarTitleMenu(content: content)
        return toolbar { menu }
    }
    /// The title keeps its place in every role.
    public func toolbarRole(_ role: ToolbarRole) -> some View { self }
    /// The color of the icons in the rows inside.
    public func listItemTint(_ tint: ListItemTint?) -> some View { listItemTint(tint?.color) }
    public func listItemTint(_ tint: Color?) -> some View { self.tint(tint) }
}
