@MainActor public protocol ToolbarContent {
    associatedtype Body: ToolbarContent
    @ToolbarContentBuilder var body: Body { get }
}

/// The items of a tool bar, each with a place of its own that doesn't depend on the others.
public struct ToolbarItems: ToolbarContent {
    struct Item {
        let placement: ToolbarItemPlacement
        let content: Group
        var path: [Int] = []
        var isPlain = false
    }

    var items: [Item]
    public var body: ToolbarItems { return self }

    func at(_ index: Int) -> ToolbarItems {
        ToolbarItems(items: items.map {
            var item = $0
            item.path.insert(index, at: 0)
            return item
        })
    }
}

private extension ToolbarContent {
    var resolved: ToolbarItems { (self as? ToolbarItems) ?? (body as? ToolbarItems) ?? body.resolved }
}

public struct ToolbarItem: ToolbarContent {
    public let body: ToolbarItems
    public init(placement: ToolbarItemPlacement = .automatic, @ViewBuilder content: () -> Group) {
        body = ToolbarItems(items: [.init(placement: placement, content: content())])
    }
    public init(id: String, placement: ToolbarItemPlacement = .automatic, @ViewBuilder content: () -> Group) {
        self.init(placement: placement, content: content)
    }
}

public struct ToolbarItemGroup: ToolbarContent {
    public let body: ToolbarItems
    public init(placement: ToolbarItemPlacement = .automatic, @ViewBuilder content: () -> Group) {
        body = ToolbarItems(items: [.init(placement: placement, content: content())])
    }
}

@MainActor @resultBuilder public enum ToolbarContentBuilder {
    public static func buildExpression(_ content: some ToolbarContent) -> ToolbarItems { content.resolved }
    @_disfavoredOverload public static func buildExpression(_ view: some View) -> ToolbarItems {
        ToolbarItems(items: [.init(placement: .automatic, content: view.group, isPlain: true)])
    }
    public static func buildBlock(_ parts: ToolbarItems...) -> ToolbarItems {
        ToolbarItems(items: parts.enumerated().flatMap { index, part in part.at(index).items })
    }
    public static func buildOptional(_ part: ToolbarItems?) -> ToolbarItems { part ?? ToolbarItems(items: []) }
    public static func buildEither(first: ToolbarItems) -> ToolbarItems { first.at(0) }
    public static func buildEither(second: ToolbarItems) -> ToolbarItems { second.at(1) }
    public static func buildLimitedAvailability(_ part: some ToolbarContent) -> ToolbarItems { part.resolved }
}

extension View {
    public func toolbar(@ToolbarContentBuilder content: () -> ToolbarItems) -> some View {
        let (items, group) = (content().items, group)
        return Group { tree in
            @MainActor func render(_ item: ToolbarItems.Item) -> [Node] { tree.render(item.content, id: item.path) }
            guard tree.hasBars else {
                // Apple shows only the bottom items here. The others stay above the content, so that checks can use them.
                var (leading, trailing): ([Node], [Node]) = ([], [])
                for item in items where item.placement.slot != .bottom {
                    let nodes = item.isPlain ? render(ToolbarItems.Item(placement: item.placement, content: item.content.padding(8).group, path: item.path))
                        : render(item)
                    if item.placement.slot == .leading { leading += nodes } else { trailing += nodes }
                }
                let content = tree.render(beside: group)
                for item in items where item.placement.slot == .bottom {
                    tree.reports.bars.append(BarItem(placement: item.placement, nodes: render(item)))
                }
                guard items.contains(where: { $0.placement.slot != .bottom }) || items.isEmpty else { return content }
                let row = Node(kind: "row", children: leading + [Node(kind: "spacer")] + trailing, gap: 8, rowAlignment: .center)
                var column = Node(kind: "column", children: [row] + content, gap: 8, alignment: .leading)
                column.isToolbar = true
                return [column]
            }
            let nodes = tree.render(beside: group)
            if items.contains(where: { $0.placement == .keyboard }) { tree.focusChange.read() }
            for item in items where item.placement != .keyboard || tree.focus != nil {
                let built = render(item)
                tree.reports.bars.append(BarItem(placement: item.placement, nodes: built))
            }
            return nodes
        }
    }

    public func toolbar(_ visibility: Visibility, for bars: ToolbarPlacement...) -> some View {
        modify {
            for bar in bars.isEmpty ? [.navigationBar] : bars {
                if visibility == .hidden { $0.hiddenBars.insert(bar == .automatic ? .navigationBar : bar) }
            }
        }
    }
    public func toolbarVisibility(_ visibility: Visibility, for bars: ToolbarPlacement...) -> some View {
        modify { if visibility == .hidden { $0.hiddenBars.formUnion(bars.map { $0 == .automatic ? .navigationBar : $0 }) } }
    }
    public func navigationBarHidden(_ hidden: Bool) -> some View {
        modify { if hidden { $0.hiddenBars.insert(.navigationBar) } }
    }
    public func navigationBarBackButtonHidden(_ hidden: Bool = true) -> some View {
        modify { if hidden { $0.hiddenBars.insert(.backButton) } }
    }

    public func navigationBarItems(leading: some View, trailing: some View) -> some View {
        toolbar {
            ToolbarItem(placement: .topBarLeading) { leading }
            ToolbarItem(placement: .topBarTrailing) { trailing }
        }
    }
    public func navigationBarItems(leading: some View) -> some View {
        toolbar { ToolbarItem(placement: .topBarLeading) { leading } }
    }
    public func navigationBarItems(trailing: some View) -> some View {
        toolbar { ToolbarItem(placement: .topBarTrailing) { trailing } }
    }
}

extension View {
    /// Views inside read the scheme. The drawing stays light.
    public func preferredColorScheme(_ scheme: ColorScheme?) -> some View {
        group.environment { $0.colorScheme = scheme ?? $0.colorScheme }
    }
}
