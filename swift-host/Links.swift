import FoundationEssentials

/// Opens a URL with the `openURL` action around it. Without one that handles it, nothing on this screen changes.
public struct Link: View, Primitive {
    public let body: Group

    public init(destination: URL, @ViewBuilder label: () -> Group) {
        let label = label()
        body = Group { tree in
            let open = tree.environment.openURL
            return tree.render(Button.styled(role: nil, label: label, .anyViews) { open(destination) }).map { node in
                var node = node
                (node.isLink, node.ordered) = (true, true)
                return node
            }
        }
    }
    @_disfavoredOverload public init(_ title: some StringProtocol, destination: URL) {
        self.init(destination: destination) { Text(String(title)) }
    }
}
