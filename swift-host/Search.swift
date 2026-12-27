public struct SearchFieldPlacement: Sendable {
    public struct NavigationBarDrawerDisplayMode: Sendable {
        public static let automatic = Self(), always = Self()
    }
    var isDrawer = false
    public static let automatic = Self(), sidebar = Self(), toolbar = Self(), toolbarPrincipal = Self()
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
    let isDrawer: Bool

    private func set(_ active: Bool) {
        isActive = active
        if let isPresented, isPresented.wrappedValue != active { isPresented.wrappedValue = active }
    }

    var body: Group {
        Group { tree in
            let isActive = isPresented?.wrappedValue ?? isActive
            let close = {
                if !text.wrappedValue.isEmpty { text.wrappedValue = "" }
                set(false)
            }
            var field = Node(kind: "field", title: prompt, value: text.wrappedValue, enter: {
                set(true)
                text.wrappedValue = $0
            }, ordered: true)
            field.fieldForm = .search
            var nodes = [field]
            if isActive { nodes.append(Node(kind: "button", title: isDrawer ? "Close" : "close", tap: close, ordered: true)) }
            let bar = BarItem(placement: isDrawer ? .search : .lowSearch, nodes: nodes)
            let inside = content.environment {
                $0.search = (isActive, close)
                if !tree.hasBars { $0.searchBar = SearchBar(item: bar) }
            }
            if tree.hasBars { tree.reports.bars.append(bar) }
            return tree.render(inside)
        }
    }
}

extension View {
    public func searchable(text: Binding<String>, placement: SearchFieldPlacement = .automatic, prompt: Text? = nil) -> some View {
        Searchable(content: group, text: text, isPresented: nil, prompt: prompt?.title ?? "Search", isDrawer: placement.isDrawer)
    }
    @_disfavoredOverload
    public func searchable(text: Binding<String>, placement: SearchFieldPlacement = .automatic, prompt: some StringProtocol) -> some View {
        Searchable(content: group, text: text, isPresented: nil, prompt: String(prompt), isDrawer: placement.isDrawer)
    }
    public func searchable(
        text: Binding<String>, isPresented: Binding<Bool>, placement: SearchFieldPlacement = .automatic, prompt: Text? = nil
    ) -> some View {
        Searchable(content: group, text: text, isPresented: isPresented, prompt: prompt?.title ?? "Search", isDrawer: placement.isDrawer)
    }
    @_disfavoredOverload public func searchable(
        text: Binding<String>, isPresented: Binding<Bool>, placement: SearchFieldPlacement = .automatic, prompt: some StringProtocol
    ) -> some View {
        Searchable(content: group, text: text, isPresented: isPresented, prompt: String(prompt), isDrawer: placement.isDrawer)
    }
}

extension EnvironmentValues {
    public var isSearching: Bool { search?.isActive ?? false }
    @MainActor public var dismissSearch: DismissSearchAction { DismissSearchAction(action: search?.close) }
}
