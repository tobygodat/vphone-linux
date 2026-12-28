extension View {
    /// A count or a short text on the view's tab, or at the end of its row in a list. Elsewhere, and for 0 or nothing, it shows nothing.
    public func badge(_ count: Int) -> some View { badged(count == 0 ? nil : Badge(text: String(count), count: count)) }
    public func badge(_ label: Text?) -> some View { badged(label.map { Badge(text: $0.title) }) }
    @_disfavoredOverload public func badge(_ label: (some StringProtocol)?) -> some View { badged(label.map { Badge(text: String($0)) }) }

    private func badged(_ badge: Badge?) -> Group {
        let inner = group
        var result = Group { tree in
            // Between a `TabView` and its tab the badge belongs to the tab, which reads it when it is added.
            if tree.tabs != nil {
                let outer = tree.badge
                tree.badge = outer ?? badge
                defer { tree.badge = outer }
                return tree.render(beside: inner)
            }
            return tree.render(beside: inner).map { node in
                var node = node
                node.badge = node.badge ?? badge
                return node
            }
        }
        (result.tag, result.badge) = (inner.tag, inner.badge ?? badge)
        return result
    }
}
