/// The columns of a split view. An iPhone in portrait shows them as one stack.
public struct NavigationSplitViewColumn: Hashable, Sendable {
    fileprivate enum Place { case sidebar, content, detail }
    fileprivate let place: Place
    public static let sidebar = Self(place: .sidebar), content = Self(place: .content), detail = Self(place: .detail)
}

public struct NavigationSplitViewVisibility: Hashable, Codable, Sendable {
    private let name: String
    public static let automatic = Self(name: "automatic"), all = Self(name: "all")
    public static let doubleColumn = Self(name: "doubleColumn"), detailOnly = Self(name: "detailOnly")
}

public protocol NavigationSplitViewStyle {}
public struct AutomaticNavigationSplitViewStyle: NavigationSplitViewStyle { public init() {} }
public struct BalancedNavigationSplitViewStyle: NavigationSplitViewStyle { public init() {} }
public struct ProminentDetailNavigationSplitViewStyle: NavigationSplitViewStyle { public init() {} }
extension NavigationSplitViewStyle where Self == AutomaticNavigationSplitViewStyle { public static var automatic: Self { Self() } }
extension NavigationSplitViewStyle where Self == BalancedNavigationSplitViewStyle { public static var balanced: Self { Self() } }
extension NavigationSplitViewStyle where Self == ProminentDetailNavigationSplitViewStyle { public static var prominentDetail: Self { Self() } }

extension View {
    /// These only matter where the columns are side by side.
    public func navigationSplitViewStyle(_ style: some NavigationSplitViewStyle) -> some View { self }
    public func navigationSplitViewColumnWidth(_ width: Double) -> some View { self }
    public func navigationSplitViewColumnWidth(min: Double? = nil, ideal: Double, max: Double? = nil) -> some View { self }
}

public struct NavigationSplitView: View {
    @State private var pushed: [[Identity]] = []
    @State private var values: [AnyHashable] = []
    @State private var memory = NavigationMemory()
    @State private var turns = 0
    private let sidebar: Group
    private let others: [() -> Group]
    private let front: Binding<NavigationSplitViewColumn>?

    private init(_ sidebar: Group, _ others: [() -> Group], _ front: Binding<NavigationSplitViewColumn>? = nil) {
        (self.sidebar, self.others, self.front) = (sidebar, others, front)
    }

    public init(@ViewBuilder sidebar: () -> Group, @ViewBuilder detail: @escaping () -> Group) { self.init(sidebar(), [detail]) }
    public init(@ViewBuilder sidebar: () -> Group, @ViewBuilder content: @escaping () -> Group, @ViewBuilder detail: @escaping () -> Group) {
        self.init(sidebar(), [content, detail])
    }
    public init(
        columnVisibility: Binding<NavigationSplitViewVisibility>, @ViewBuilder sidebar: () -> Group, @ViewBuilder detail: @escaping () -> Group
    ) { self.init(sidebar(), [detail]) }
    public init(
        columnVisibility: Binding<NavigationSplitViewVisibility>,
        @ViewBuilder sidebar: () -> Group, @ViewBuilder content: @escaping () -> Group, @ViewBuilder detail: @escaping () -> Group
    ) { self.init(sidebar(), [content, detail]) }
    public init(
        preferredCompactColumn: Binding<NavigationSplitViewColumn>, @ViewBuilder sidebar: () -> Group, @ViewBuilder detail: @escaping () -> Group
    ) { self.init(sidebar(), [detail], preferredCompactColumn) }
    public init(
        preferredCompactColumn: Binding<NavigationSplitViewColumn>,
        @ViewBuilder sidebar: () -> Group, @ViewBuilder content: @escaping () -> Group, @ViewBuilder detail: @escaping () -> Group
    ) { self.init(sidebar(), [content, detail], preferredCompactColumn) }
    public init(
        columnVisibility: Binding<NavigationSplitViewVisibility>, preferredCompactColumn: Binding<NavigationSplitViewColumn>,
        @ViewBuilder sidebar: () -> Group, @ViewBuilder detail: @escaping () -> Group
    ) { self.init(sidebar(), [detail], preferredCompactColumn) }
    public init(
        columnVisibility: Binding<NavigationSplitViewVisibility>, preferredCompactColumn: Binding<NavigationSplitViewColumn>,
        @ViewBuilder sidebar: () -> Group, @ViewBuilder content: @escaping () -> Group, @ViewBuilder detail: @escaping () -> Group
    ) { self.init(sidebar(), [content, detail], preferredCompactColumn) }

    public var body: Group {
        let last = others.count
        let place = front.map { front in
            Binding<Int>(get: {
                switch front.wrappedValue.place {
                case .sidebar: 0
                case .content: 1
                case .detail: last
                }
            }, set: { front.wrappedValue = $0 == 0 ? .sidebar : $0 == last ? .detail : .content })
        }
        // A list between the other two columns is plain.
        let columns = others.count > 1 ? [{ [others] in others[0]().listStyle(.plain).group }, others[1]] : others
        _ = turns
        return Group { $0.stack(sidebar, PathAccess($values), pushed: $pushed, memory, columns: columns, front: place) { turns += 1 } }
    }
}
