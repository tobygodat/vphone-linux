public struct TabRole: Hashable, Sendable {
    public static let search = Self()
}

/// A tab with a role. As recorded, the search tab stands last in the bar, and without a label of its own it is called "Search".
extension Tab {
    public init(value: Value, role: TabRole?, @ViewBuilder content: @escaping () -> Group) {
        self.init(value: value, role: role, content: content) { TabParts.usual(role) }
    }
    public init(value: Value, role: TabRole?, @ViewBuilder content: @escaping () -> Group, @ViewBuilder label: () -> Group) {
        self.init(TabParts.make(content, AnyHashable(value), label(), isSearch: role == .search))
    }
    @_disfavoredOverload public init(
        _ title: some StringProtocol, systemImage: String, value: Value, role: TabRole?, @ViewBuilder content: @escaping () -> Group
    ) {
        self.init(value: value, role: role, content: content) { Label(title, systemImage: systemImage) }
    }
}

extension Tab where Value == Never {
    public init(role: TabRole?, @ViewBuilder content: @escaping () -> Group) {
        self.init(role: role, content: content) { TabParts.usual(role) }
    }
    public init(role: TabRole?, @ViewBuilder content: @escaping () -> Group, @ViewBuilder label: () -> Group) {
        self.init(TabParts.make(content, nil, label(), isSearch: role == .search))
    }
    @_disfavoredOverload public init(_ title: some StringProtocol, systemImage: String, role: TabRole?, @ViewBuilder content: @escaping () -> Group) {
        self.init(role: role, content: content) { Label(title, systemImage: systemImage) }
    }
}

private extension TabParts {
    @ViewBuilder static func usual(_ role: TabRole?) -> Group {
        if role == .search { Label("Search", systemImage: "magnifyingglass") }
    }
}
