/// Which tabs exist while a `TabView` builds them, and which one is on show.
@MainActor final class TabState: Source {
    struct Tab {
        let tag: AnyHashable?
        let button: [Node]
        var isLast = false
    }

    var shown = 0
    var visited: Set<Int> = []
    fileprivate(set) var tabs: [Tab] = []
    /// Whether the next tab has the search role. It stands last in the bar.
    fileprivate var isSearch = false
    fileprivate(set) var found = false
    /// The selection that named no tab. Like the first screen, it shows the first tab.
    fileprivate var unknown: AnyHashable?
    fileprivate var isShown: (Int, AnyHashable?) -> Bool = { _, _ in false }
    fileprivate(set) var select: (Int, AnyHashable?) -> Void = { _, _ in }
    /// Set in the page style.
    var pages: Pages?

    /// Adds a tab. Its content is built from its first visit on, and seen only while it is selected.
    fileprivate func add(_ tag: AnyHashable?, _ badge: Badge?, item: Group, content: () -> [Node], in tree: ViewTree) -> [Node] {
        let index = tabs.count, isSearch = isSearch
        self.isSearch = false
        let select = select
        var nodes = tree.render(item, id: index)
        if let pages {
            if nodes.contains(where: { $0.leaves().contains(where: \.isSymbol) }) { pages.hasSymbols = true }
            nodes = []
        }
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
        for i in nodes.indices { (nodes[i].isTab, nodes[i].isSelected, nodes[i].badge) = (true, isSelected, badge?.onTab) }
        tabs.append(Tab(tag: tag, button: nodes, isLast: isSearch))
        guard visited.contains(index) else { return [] }
        let outer = (tree.tabs, tree.tag, tree.badge)
        (tree.tabs, tree.tag, tree.badge) = (nil, nil, nil)
        defer { (tree.tabs, tree.tag, tree.badge) = outer }
        return tree.hiding(unless: { isSelected }, hasAppeared: pages.map { pages in { pages.appeared.contains(index) } }) {
            guard !tree.hasBars else {
                let isInTab = tree.screen?.isInTab
                tree.screen?.isInTab = true
                defer { if let isInTab { tree.screen?.isInTab = isInTab } }
                return content()
            }
            let start = tree.reports.end
            return tree.docked(content(), since: start)
        }
    }
}

/// One view in a `TabView`, or one row of a `ForEach` there.
public struct TabContent {
    fileprivate var id: [AnyHashable] = []
    fileprivate let group: Group
}

@preconcurrency @MainActor @resultBuilder public enum TabContentBuilder<Selection: Hashable> {
    /// With the type of the selection known, a tab's value can be written as `.home`.
    public static func buildExpression(_ tab: Tab<Selection>) -> [TabContent] { [TabContent(group: tab.body)] }
    public static func buildExpression(_ view: some View) -> [TabContent] { [TabContent(group: view.group)] }
    public static func buildExpression(_ rows: ForEach) -> [TabContent] {
        rows.rows.enumerated().map { offset, row in
            var group = row.1
            group.tag = group.tag ?? (rows.tagsAreOffsets ? AnyHashable(offset) : row.0)
            return TabContent(id: [row.0], group: group)
        }
    }
    public static func buildBlock(_ parts: [TabContent]...) -> [TabContent] {
        parts.enumerated().flatMap { index, part in part.map { TabContent(id: [index] + $0.id, group: $0.group) } }
    }
    public static func buildOptional(_ part: [TabContent]?) -> [TabContent] { [TabContent(group: ViewBuilder.buildOptional(part.map(join)))] }
    public static func buildEither(first: [TabContent]) -> [TabContent] { [TabContent(group: ViewBuilder.buildEither(first: join(first)))] }
    public static func buildEither(second: [TabContent]) -> [TabContent] { [TabContent(group: ViewBuilder.buildEither(second: join(second)))] }
    public static func buildLimitedAvailability(_ part: [TabContent]) -> [TabContent] { part }
    private static func join(_ part: [TabContent]) -> Group { part.reduce(Group([])) { ViewBuilder.buildBlock($0, $1.group) } }
}

public struct TabView: View, Primitive {
    public let body: Group

    public init(@TabContentBuilder<Never> content: () -> [TabContent]) {
        self.init(value: { nil }, set: { _ in }, content: content)
    }

    public init<Selection: Hashable>(selection: Binding<Selection>, @TabContentBuilder<Selection> content: () -> [TabContent]) {
        self.init(value: { AnyHashable(selection.wrappedValue) }, set: { tag in
            // The tag of an optional selection may be given without the optional.
            if let value = tag.base as? Selection { selection.wrappedValue = value }
        }, typed: { ($0.base as? Selection).map { AnyHashable($0) } ?? $0 }, content: content)
    }

    /// `typed` gives a tag the type of the selection, because `Place.home` and an optional with it are not equal.
    private init(value: @escaping () -> AnyHashable?, set: @escaping (AnyHashable) -> Void, typed: @escaping (AnyHashable) -> AnyHashable = { $0 }, content: () -> [TabContent]) {
        let children = content()
        body = Group { tree in
            tree.keep { (last: TabState?) in last ?? TabState() } _: { state in
                state.read()
                state.pages = Pages.of(state, tree)
                state.select = { [unowned state] index, tag in
                    guard index != state.shown else { return }
                    state.shown = index
                    state.changed()
                    if let tag { set(tag) }
                }
                let selection = value()
                let content = Self.build(children, state, selection, typed, in: tree)
                var column = Node(kind: "column", children: content)
                column.ordered = true
                var after: [Node] = []
                if let pages = state.pages {
                    after = pages.finish(&column, in: tree)
                } else if !content.contains(where: { $0.hides(.tabBar) }) {
                    column.isTabs = true
                    var row = Node(kind: "row", children: (state.tabs.filter { !$0.isLast } + state.tabs.filter(\.isLast)).flatMap(\.button))
                    let accessory: TabAccessory? = tree.environment[.tabAccessory, default: nil]
                    if let accessory, accessory.level == ObjectIdentifier(tree.level) {
                        var above = Node(kind: "row", children: tree.render(accessory.view, id: "accessory"))
                        above.slot = "accessory"
                        row.children!.append(above)
                    }
                    BarStyling.tabs?(&row)
                    column.children!.append(row)
                }
                guard !state.found, let last = state.tabs.indices.last else { return [column] + after }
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

    private static func build(_ children: [TabContent], _ state: TabState, _ selection: AnyHashable?, _ typed: @escaping (AnyHashable) -> AnyHashable, in tree: ViewTree) -> [Node] {
        // Most tabs show their tag before they are built, so most selections without a tab are known at once.
        let isUnknown = selection != nil && !children.contains { $0.group.tag.map(typed) == selection }
            && (selection == state.unknown || children.allSatisfy { $0.group.tag != nil })
        let shown = state.shown
        (state.tabs, state.found) = ([], false)
        state.isShown = { index, tag in selection == nil ? index == shown : tag.map(typed) == selection || isUnknown && index == 0 }
        let outer = (tree.tabs, tree.tag, tree.badge)
        defer { (tree.tabs, tree.tag, tree.badge) = outer }
        return children.flatMap { child in
            (tree.tabs, tree.tag, tree.badge) = (state, nil, nil)
            let (first, was) = (state.tabs.count, state.found)
            return tree.hiding(unless: { state.found != was }, hasAppeared: state.pages.map { pages in
                { (first..<state.tabs.count).contains(where: pages.appeared.contains) }
            }) {
                let nodes = tree.render(child.group, id: child.id)
                // A view without `.tabItem` gets a tab without a name. An `if` that shows nothing gets no tab.
                guard state.tabs.count == first, !nodes.isEmpty else { return nodes }
                return state.add(tree.tag ?? child.group.tag, tree.badge, item: Group([]), content: { nodes }, in: tree)
            }
        }
    }
}

/// A tab with its name, symbol and value, as iOS 18 writes it.
public struct Tab<Value: Hashable>: View, Primitive {
    public let body: Group
    init(_ body: Group) { self.body = body }

    public init(value: Value, @ViewBuilder content: @escaping () -> Group, @ViewBuilder label: () -> Group) {
        self.init(TabParts.make(content, AnyHashable(value), label()))
    }
    @_disfavoredOverload public init(
        _ title: some StringProtocol, systemImage: String, value: Value, @ViewBuilder content: @escaping () -> Group
    ) {
        self.init(value: value, content: content) { Label(title, systemImage: systemImage) }
    }
}

extension Tab where Value == Never {
    public init(@ViewBuilder content: @escaping () -> Group, @ViewBuilder label: () -> Group) {
        self.init(TabParts.make(content, nil, label()))
    }
    @_disfavoredOverload public init(_ title: some StringProtocol, systemImage: String, @ViewBuilder content: @escaping () -> Group) {
        self.init(content: content) { Label(title, systemImage: systemImage) }
    }
}

@MainActor enum TabParts {
    static func make(_ content: @escaping () -> Group, _ value: AnyHashable?, _ label: Group, isSearch: Bool = false) -> Group {
        var tab = Destination(content: content).tabItem { label }.group
        if isSearch {
            let plain = tab
            tab = Group { tree in
                (tree.tabs as? TabState)?.isSearch = true
                return tree.render(plain)
            }
        }
        return value.map { tab.tag($0).group } ?? tab
    }
}

extension View {
    /// Names the view's tab. Without a `TabView` around it, it changes nothing.
    public func tabItem(@ViewBuilder _ label: () -> Group) -> some View {
        let (group, label) = (group, label())
        var result = Group { tree in
            guard let tabs = tree.tabs as? TabState else { return tree.render(beside: group) }
            let level = ObjectIdentifier(tree.level)
            let content = tabs.isSearch ? group : group.environment { $0[.tabLevel, default: ObjectIdentifier?.none] = level }
            return tabs.add(tree.tag ?? group.tag, tree.badge ?? group.badge, item: label, content: { tree.render(beside: content) }, in: tree)
        }
        (result.tag, result.badge) = (group.tag, group.badge)
        return result
    }

    public func tag<Value: Hashable>(_ tag: Value) -> some View {
        let value = AnyHashable(tag), isOptional = Value.self is ExpressibleByNilLiteral.Type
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
                if node.tag == nil { (node.tag, node.hasOptionalTag) = (value, isOptional) }
                return node
            }
        }
        result.tag = value
        return result
    }
}
