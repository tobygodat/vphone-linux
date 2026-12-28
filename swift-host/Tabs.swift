/// Which tabs exist while a `TabView` builds them, and which one is on show.
@MainActor final class TabState: Source {
    struct Tab {
        let tag: AnyHashable?
        let button: [Node]
    }

    var shown = 0
    var visited: Set<Int> = []
    fileprivate(set) var tabs: [Tab] = []
    fileprivate var found = false
    /// The selection that named no tab. Like the first screen, it shows the first tab.
    fileprivate var unknown: AnyHashable?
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
            nodes = tree.render(Group(nodes).control("button", .anyViews) { select(index, tag) })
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
        return tree.hiding(unless: { isSelected }) {
            guard !tree.hasBars else { return content() }
            let start = tree.reports.end
            return tree.docked(content(), since: start)
        }
    }
}

@preconcurrency @MainActor @resultBuilder public enum TabContentBuilder {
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

    public init(@TabContentBuilder content: () -> [Group]) {
        self.init(value: { nil }, set: { _ in }, content: content)
    }

    public init<Selection: Hashable>(selection: Binding<Selection>, @TabContentBuilder content: () -> [Group]) {
        self.init(value: { AnyHashable(selection.wrappedValue) }, set: { tag in
            // The tag of an optional selection may be given without the optional.
            if let value = tag.base as? Selection { selection.wrappedValue = value }
        }, content: content)
    }

    private init(value: @escaping () -> AnyHashable?, set: @escaping (AnyHashable) -> Void, content: () -> [Group]) {
        let children = content()
        body = Group { tree in
            tree.keep { (last: TabState?) in last ?? TabState() } _: { state in
                state.read()
                state.select = { [unowned state] index, tag in
                    guard index != state.shown else { return }
                    state.shown = index
                    state.changed()
                    if let tag { set(tag) }
                }
                let selection = value()
                let content = Self.build(children, state, selection, in: tree)
                var column = Node(kind: "column", children: content)
                column.ordered = true
                if !content.contains(where: { $0.hides(.tabBar) }) {
                    column.isTabs = true
                    column.children!.append(Node(kind: "row", children: state.tabs.flatMap(\.button)))
                }
                guard !state.found, let last = state.tabs.indices.last else { return [column] }
                // No tab was right, which is known only now. The next build shows another one.
                let retry = {
                    state.shown = selection == nil ? min(state.shown, last) : 0
                    state.unknown = selection
                    state.changed()
                }
                return [column] + tree.render(beside: Group { tree in
                    tree.report { [] } as: { Report(appear: retry, update: { _ in retry }) }
                })
            }
        }
    }

    private static func build(_ children: [Group], _ state: TabState, _ selection: AnyHashable?, in tree: ViewTree) -> [Node] {
        // Most tabs show their tag before they are built, so most selections without a tab are known at once.
        let isUnknown = selection != nil && !children.contains { $0.tag == selection }
            && (selection == state.unknown || children.allSatisfy { $0.tag != nil })
        let shown = state.shown
        (state.tabs, state.found) = ([], false)
        state.isShown = { index, tag in selection == nil ? index == shown : tag == selection || isUnknown && index == 0 }
        let outer = (tree.tabs, tree.tag)
        defer { (tree.tabs, tree.tag) = outer }
        return children.enumerated().flatMap { index, child in
            (tree.tabs, tree.tag) = (state, nil)
            let (first, was) = (state.tabs.count, state.found)
            return tree.hiding(unless: { state.found != was }) {
                let nodes = tree.render(child, id: index)
                guard state.tabs.count == first else { return nodes }
                // A view without `.tabItem` gets a tab without a name.
                return state.add(tree.tag ?? child.tag, item: Group([]), content: { nodes }, in: tree)
            }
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
    @_disfavoredOverload public init(_ title: some StringProtocol, systemImage: String, @ViewBuilder content: @escaping () -> Group) {
        self.init(content: content) { Label(title, systemImage: systemImage) }
    }
    @_disfavoredOverload public init(
        _ title: some StringProtocol, systemImage: String, value: some Hashable, @ViewBuilder content: @escaping () -> Group
    ) {
        self.init(value: value, content: content) { Label(title, systemImage: systemImage) }
    }

    private static func make(_ content: @escaping () -> Group, _ value: AnyHashable?, _ label: Group) -> Group {
        let tab = Destination(content: content).tabItem { label }.group
        return value.map { tab.tag($0).group } ?? tab
    }
}

extension View {
    /// Names the view's tab. Without a `TabView` around it, it changes nothing.
    public func tabItem(@ViewBuilder _ label: () -> Group) -> some View {
        let (group, label) = (group, label())
        var result = Group { tree in
            guard let tabs = tree.tabs as? TabState else { return tree.render(beside: group) }
            return tabs.add(tree.tag ?? group.tag, item: label, content: { tree.render(beside: group) }, in: tree)
        }
        result.tag = group.tag
        return result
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
