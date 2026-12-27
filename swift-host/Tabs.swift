/// Which tabs exist while a `TabView` builds them, and which one is on show.
@MainActor final class TabState {
    struct Tab {
        let tag: AnyHashable?
        let button: [Node]
    }

    var shown = 0
    var visited: Set<Int> = []
    fileprivate(set) var tabs: [Tab] = []
    fileprivate var found = false
    fileprivate var isShown: (Int, AnyHashable?) -> Bool = { _, _ in false }
    fileprivate var select: (Int, AnyHashable?) -> Void = { _, _ in }

    /// Adds a tab. Its content is built from its first visit on, and seen only while it is selected.
    fileprivate func add(_ tag: AnyHashable?, item: Group, content: () -> [Node], in tree: ViewTree) -> [Node] {
        let index = tabs.count
        let select = select
        var nodes = tree.render(item, id: index)
        if nodes.isEmpty {
            nodes = [Node(kind: "spacer")]
        } else {
            if nodes.count > 1 { nodes = [Node(kind: "row", children: nodes)] }
            nodes = tree.render(Group(nodes).control("button") { select(index, tag) })
        }
        let isSelected = !found && isShown(index, tag)
        if isSelected {
            found = true
            shown = index
            visited.insert(index)
        }
        for i in nodes.indices { nodes[i].isSelected = isSelected }
        tabs.append(Tab(tag: tag, button: nodes))
        guard visited.contains(index) else { return [] }
        let outer = (tree.tabs, tree.tag)
        (tree.tabs, tree.tag) = (nil, nil)
        defer { (tree.tabs, tree.tag) = outer }
        return tree.hiding(unless: { isSelected }, content)
    }
}

@MainActor @resultBuilder public enum TabContentBuilder {
    public static func buildExpression(_ view: some View) -> [Group] { [view.group] }
    public static func buildBlock(_ parts: [Group]...) -> [Group] { parts.flatMap { $0 } }
    public static func buildOptional(_ part: [Group]?) -> [Group] { [ViewBuilder.buildOptional(part.map(join))] }
    public static func buildEither(first: [Group]) -> [Group] { [ViewBuilder.buildEither(first: join(first))] }
    public static func buildEither(second: [Group]) -> [Group] { [ViewBuilder.buildEither(second: join(second))] }
    public static func buildLimitedAvailability(_ part: [Group]) -> [Group] { part }
    private static func join(_ part: [Group]) -> Group { part.reduce(Group([])) { ViewBuilder.buildBlock($0, $1) } }
}

public struct TabView: View, Primitive {
    public let body: Group

    public init(@TabContentBuilder content: @escaping () -> [Group]) {
        self.init(value: { nil }, set: { _ in }, content: content)
    }

    public init<Selection: Hashable>(selection: Binding<Selection>, @TabContentBuilder content: @escaping () -> [Group]) {
        self.init(value: { AnyHashable(selection.wrappedValue) }, set: { tag in
            // The tag of an optional selection may be given without the optional.
            if let value = tag.base as? Selection { selection.wrappedValue = value }
        }, content: content)
    }

    private init(value: @escaping () -> AnyHashable?, set: @escaping (AnyHashable) -> Void, content: @escaping () -> [Group]) {
        body = Group { tree in
            var state: TabState!
            var nodes: [Node] = []
            let tabs = Group { tree in
                @MainActor func build(_ isShown: @escaping (Int, AnyHashable?) -> Bool) -> [Node] {
                    (state.tabs, state.found, state.isShown) = ([], false, isShown)
                    let outer = (tree.tabs, tree.tag)
                    defer { (tree.tabs, tree.tag) = outer }
                    return content().enumerated().flatMap { index, child in
                        (tree.tabs, tree.tag) = (state, nil)
                        let (first, was) = (state.tabs.count, state.found)
                        return tree.hiding(unless: { state.found != was }) {
                            var nodes = tree.render(child, id: index)
                            if state.tabs.count == first {
                                // A view without `.tabItem` gets a tab without a name.
                                let own = nodes
                                nodes = state.add(tree.tag, item: Group([]), content: { own }, in: tree)
                            }
                            return nodes
                        }
                    }
                }
                let selection = value()
                // Like the first screen, a selection that names no tab shows the first one.
                let shown = selection == nil ? state.shown : 0
                nodes = build { index, tag in selection.map { $0 == tag } ?? (index == shown) }
                if !state.found, !state.tabs.isEmpty {
                    let last = min(shown, state.tabs.count - 1)
                    nodes = build { index, _ in index == last }
                }
                return nodes
            }
            let content = tree.keep(beside: tabs) { (last: TabState?) in
                state = last ?? TabState()
                state.select = { [state = state!] index, tag in
                    guard index != state.shown else { return }
                    state.shown = index
                    if let tag { set(tag) }
                }
                return state
            }
            var column = Node(kind: "column", children: content)
            column.ordered = true
            if !content.contains(where: { $0.hides(.tabBar) }) {
                column.isTabs = true
                column.children!.append(Node(kind: "row", children: state.tabs.flatMap(\.button)))
            }
            return [column]
        }
    }
}

/// A tab with its name, symbol and value, as iOS 18 writes it.
public struct Tab: View, Primitive {
    public let body: Group

    public init(@ViewBuilder content: @escaping () -> Group, @ViewBuilder label: () -> Group) {
        body = Tab.make(content, nil, label())
    }
    public init(value: some Hashable, @ViewBuilder content: @escaping () -> Group, @ViewBuilder label: () -> Group) {
        body = Tab.make(content, AnyHashable(value), label())
    }
    @_disfavoredOverload public init(_ title: String, systemImage: String, @ViewBuilder content: @escaping () -> Group) {
        self.init(content: content) { Label(title, systemImage: systemImage) }
    }
    @_disfavoredOverload public init(
        _ title: String, systemImage: String, value: some Hashable, @ViewBuilder content: @escaping () -> Group
    ) {
        self.init(value: value, content: content) { Label(title, systemImage: systemImage) }
    }

    private static func make(_ content: @escaping () -> Group, _ value: AnyHashable?, _ label: Group) -> Group {
        let tab = Group { $0.render(content()) }.tabItem { label }
        return value.map { tab.tag($0).group } ?? tab.group
    }
}

extension View {
    /// Names the view's tab. Without a `TabView` around it, it changes nothing.
    public func tabItem(@ViewBuilder _ label: () -> Group) -> some View {
        let (group, label) = (group, label())
        return Group { tree in
            guard let tabs = tree.tabs else { return tree.render(beside: group) }
            return tabs.add(tree.tag ?? group.tag, item: label, content: { tree.render(beside: group) }, in: tree)
        }
    }

    public func tag(_ tag: some Hashable) -> some View {
        let value = AnyHashable(tag)
        let inner = group
        var result: Group
        if case .ready = inner.content {
            result = inner
        } else {
            result = Group { tree in
                let outer = tree.tag
                tree.tag = value
                defer { tree.tag = outer }
                return tree.render(beside: inner)
            }
        }
        result = result.map { nodes in
            nodes.map { node in
                var node = node
                node.tag = node.tag ?? value
                return node
            }
        }
        result.tag = value
        return result
    }
}
