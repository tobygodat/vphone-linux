extension View {
    /// The bar stands at the edge of the view, which gets what is left. Backgrounds and scrolled content still reach under it.
    public func safeAreaInset(
        edge: VerticalEdge, alignment: HorizontalAlignment = .center, spacing: Double? = nil, @ViewBuilder content: () -> Group
    ) -> some View {
        beside(content(), edge == .top ? .top : .bottom, spacing ?? 8) { Node(kind: "column", children: $0, alignment: alignment) }
    }
    public func safeAreaInset(
        edge: HorizontalEdge, alignment: VerticalAlignment = .center, spacing: Double? = nil, @ViewBuilder content: () -> Group
    ) -> some View {
        beside(content(), edge == .leading ? .leading : .trailing, spacing ?? 8) { Node(kind: "row", children: $0, rowAlignment: alignment) }
    }

    /// As recorded, a bar leaves no space, unlike an inset.
    public func safeAreaBar(
        edge: VerticalEdge, alignment: HorizontalAlignment = .center, spacing: Double? = nil, @ViewBuilder content: () -> Group
    ) -> some View { safeAreaInset(edge: edge, alignment: alignment, spacing: spacing ?? 0, content: content) }
    public func safeAreaBar(
        edge: HorizontalEdge, alignment: VerticalAlignment = .center, spacing: Double? = nil, @ViewBuilder content: () -> Group
    ) -> some View { safeAreaInset(edge: edge, alignment: alignment, spacing: spacing ?? 0, content: content) }

    private func beside(_ bar: Group, _ edge: Edge, _ gap: Double, _ stack: @escaping ([Node]) -> Node) -> Group {
        ViewBuilder.pair(group, bar) { content, bar in
            guard !bar.isEmpty else { return content }
            let isRow = edge == .leading || edge == .trailing, isFirst = edge == .top || edge == .leading
            func one(_ nodes: [Node]) -> Node { nodes.count == 1 ? nodes[0] : Node(kind: "column", children: nodes) }
            var bar = one(bar)
            bar.order(.fixed(width: isRow, height: !isRow))
            var node = stack(isFirst ? [bar, one(content)] : [one(content), bar])
            (node.gap, node.isSpaced, node.ordered) = (gap, true, true)
            node.text.set("barEdge", "\"\(edge)\"")
            return [node]
        }
    }

    /// A scroll view keeps its size, and only what it scrolls moves in.
    public func safeAreaPadding(_ insets: EdgeInsets) -> some View {
        modify { node in
            let edges = [insets.top, insets.leading, insets.bottom, insets.trailing]
            guard node.kind == "scroll", let children = node.children else { return node.order(.padding(edges)) }
            var inside = Node(kind: "column", children: children)
            inside.order(.padding(edges))
            node.children = [inside]
        }
    }
    public func safeAreaPadding(_ edges: Edge.Set = .all, _ length: Double? = nil) -> some View {
        func part(_ edge: Edge.Set) -> Double { edges.contains(edge) ? length ?? 16 : 0 }
        return safeAreaPadding(EdgeInsets(top: part(.top), leading: part(.leading), bottom: part(.bottom), trailing: part(.trailing)))
    }
    public func safeAreaPadding(_ length: Double) -> some View { safeAreaPadding(.all, length) }
}
