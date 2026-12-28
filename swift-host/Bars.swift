@preconcurrency @MainActor public protocol ToolbarContent {
    associatedtype Body: ToolbarContent
    @ToolbarContentBuilder var body: Body { get }
}

/// The items of a tool bar, each with a place of its own that doesn't depend on the others.
public struct ToolbarItems: ToolbarContent {
    struct Item {
        let placement: ToolbarItemPlacement
        let content: Group
        var path: [Int] = []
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

extension ToolbarContent {
    fileprivate var resolved: ToolbarItems { (self as? ToolbarItems) ?? (body as? ToolbarItems) ?? body.resolved }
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

extension ToolbarContent {
    /// Hidden, each view stands on its own, without glass behind it.
    public func sharedBackgroundVisibility(_ visibility: Visibility) -> some ToolbarContent {
        guard visibility == .hidden else { return resolved }
        return ToolbarItems(items: resolved.items.map { item in
            ToolbarItems.Item(placement: item.placement, content: item.content.map { nodes in
                nodes.map { node in
                    var node = node
                    node.setText("isBare", "true")
                    return node
                }
            }, path: item.path)
        })
    }
}

@preconcurrency @MainActor @resultBuilder public enum ToolbarContentBuilder {
    public static func buildExpression(_ content: some ToolbarContent) -> ToolbarItems { content.resolved }
    @_disfavoredOverload public static func buildExpression(_ view: some View) -> ToolbarItems {
        ToolbarItems(items: [.init(placement: .automatic, content: view.group)])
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
            @MainActor func render(_ item: ToolbarItems.Item) -> [Node] {
                let outer = tree.isInBar
                tree.isInBar = [.leading, .trailing, .bottom].contains(item.placement.slot)
                defer { tree.isInBar = outer }
                return tree.render(item.content, id: item.path)
            }
            let nodes = tree.render(beside: group)
            if items.contains(where: { $0.placement == .keyboard }) { tree.focusChange.read() }
            for item in items where item.placement != .keyboard || tree.focus != nil {
                // Without a navigation stack, iOS shows only the bottom items and those over the keyboard.
                let isLost = !tree.hasBars && ![.bottom, .keyboard].contains(item.placement.slot)
                if !isLost, item.placement.isSecondary { continue }
                let built = isLost ? [] : render(item)
                tree.reports.bars.append(BarItem(placement: item.placement, nodes: built, isLost: isLost))
            }
            if tree.hasBars, let menu = BarStyling.overflow {
                let hidden = items.filter(\.placement.isSecondary)
                if !hidden.isEmpty {
                    let inside = Group { tree in hidden.flatMap { tree.render($0.content, id: $0.path) } }
                    tree.reports.bars.append(BarItem(placement: hidden[0].placement, nodes: tree.render(menu(inside), id: "overflow")))
                }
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
