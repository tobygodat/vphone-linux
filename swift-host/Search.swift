public struct SearchFieldPlacement: Sendable {
    public struct NavigationBarDrawerDisplayMode: Sendable {
        public static let automatic = Self(), always = Self()
    }
    var isDrawer = false, isAutomatic = false
    public static let automatic = Self(isAutomatic: true), sidebar = Self(), toolbar = Self(), toolbarPrincipal = Self()
    public static let navigationBarDrawer = Self(isDrawer: true)
    public static func navigationBarDrawer(displayMode: NavigationBarDrawerDisplayMode) -> Self { navigationBarDrawer }
}

/// Closes the search that is open around a view, and empties its text.
@preconcurrency @MainActor public struct DismissSearchAction {
    let action: (() -> Void)?
    public func callAsFunction() { action?() }
}

/// The search field of a screen, below its title or at the bottom. Typing in it starts a search, which hides the title until it ends.
private struct Searchable: View {
    @State private var isActive = false
    let content: Group
    let text: Binding<String>
    let isPresented: Binding<Bool>?
    let prompt: String
    let placement: SearchFieldPlacement

    private func set(_ active: Bool) {
        isActive = active
        if let isPresented, isPresented.wrappedValue != active { isPresented.wrappedValue = active }
    }

    private static func low(_ nodes: [Node], _ items: [BarItem], _ scopes: Node?, _ usual: ([BarItem]) -> Node) -> Node {
        let field = Node.bar(items, [.lowSearch])
        let others = items.filter { $0.placement != .lowSearch }
        if !Node.bar(others, [.bottom]).isEmpty {
            Host.unsupported = "A bottom bar next to a search field is unsupported. Use the placement .navigationBarDrawer(displayMode: .always)."
        }
        let isOpen = field.contains { $0.children?.count == 2 }
        let screen = !isOpen ? [usual(others)] : scopes.map { [barred([$0], nodes)] } ?? nodes
        var column = Node(kind: "column", children: screen + [Node(kind: "row", children: field)])
        (column.isDocked, column.ordered) = (true, true)
        return column
    }

    /// An open search takes the whole bar.
    private static func drawer(_ nodes: [Node], _ items: [BarItem], _ scopes: Node?, _ usual: ([BarItem]) -> Node) -> Node {
        let field = Node.bar(items, [.search])
        guard field.contains(where: { $0.children?.count == 2 }), !nodes.contains(where: { $0.hides(.navigationBar) }) else { return usual(items) }
        return barred(field + (scopes.map { [$0] } ?? []), nodes)
    }

    private static func barred(_ bar: [Node], _ nodes: [Node]) -> Node {
        var column = Node(kind: "column", children: [Node(kind: "row", children: bar)] + nodes, gap: 18, alignment: .leading, ordered: true)
        column.navigationBar = .inline
        return column
    }

    var body: Group {
        Group { tree in
            let isActive = isPresented?.wrappedValue ?? isActive
            // As recorded in SearchTabs, the field of a screen in a tab hides above its content until someone pulls it down.
            let tab: ObjectIdentifier? = tree.environment[.tabLevel, default: nil]
            let isAway = placement.isAutomatic && tab == ObjectIdentifier(tree.level), isDrawer = placement.isDrawer || isAway
            let close = {
                if !text.wrappedValue.isEmpty { text.wrappedValue = "" }
                set(false)
            }
            var field = Node(kind: "field", title: prompt, value: text.wrappedValue, enter: {
                set(true)
                text.wrappedValue = $0
            }, ordered: true)
            field.fieldForm = .search
            if isAway, !isActive { field.setText("isAway", "true") }
            var nodes = [field]
            if isActive { nodes.append(Node(kind: "button", title: isDrawer ? "Close" : "close", tap: close, ordered: true)) }
            var scopes: Node?
            let choice: ScopeChoice? = tree.environment[.searchScopes, default: nil]
            if let choice, choice.shows(isActive, text.wrappedValue) {
                scopes = Node(kind: "row", children: tree.render(choice.picker, id: "scopes"))
                scopes?.slot = "scopes"
            }
            let bar = BarItem(placement: isDrawer ? .search : .lowSearch, nodes: nodes) { nodes, items, usual in
                isDrawer ? Self.drawer(nodes, items, scopes, usual) : Self.low(nodes, items, scopes, usual)
            }
            let inside = content.environment {
                $0.search = (isActive, close)
                if choice != nil { $0[.searchScopes, default: ScopeChoice?.none] = nil }
                if !tree.hasBars { $0.searchBar = SearchBar(item: bar) }
            }
            if tree.hasBars { tree.reports.bars.append(bar) }
            return tree.render(inside)
        }
    }
}

extension View {
    public func searchable(text: Binding<String>, placement: SearchFieldPlacement = .automatic, prompt: Text? = nil) -> some View {
        Searchable(content: group, text: text, isPresented: nil, prompt: prompt?.title ?? "Search", placement: placement)
    }
    @_disfavoredOverload
    public func searchable(text: Binding<String>, placement: SearchFieldPlacement = .automatic, prompt: some StringProtocol) -> some View {
        Searchable(content: group, text: text, isPresented: nil, prompt: String(prompt), placement: placement)
    }
    public func searchable(
        text: Binding<String>, isPresented: Binding<Bool>, placement: SearchFieldPlacement = .automatic, prompt: Text? = nil
    ) -> some View {
        Searchable(content: group, text: text, isPresented: isPresented, prompt: prompt?.title ?? "Search", placement: placement)
    }
    @_disfavoredOverload public func searchable(
        text: Binding<String>, isPresented: Binding<Bool>, placement: SearchFieldPlacement = .automatic, prompt: some StringProtocol
    ) -> some View {
        Searchable(content: group, text: text, isPresented: isPresented, prompt: String(prompt), placement: placement)
    }
}

extension EnvironmentValues {
    fileprivate var search: (isActive: Bool, close: () -> Void)? {
        get { self[.search, default: nil] }
        set { self[.search, default: nil] = newValue }
    }
    public var isSearching: Bool { search?.isActive ?? false }
    @MainActor public var dismissSearch: DismissSearchAction { DismissSearchAction(action: search?.close) }
}
