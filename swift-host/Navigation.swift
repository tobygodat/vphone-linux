/// A way from one navigation screen to another, which a link or `navigationDestination` offers while its view is there.
struct Way {
    enum Kind {
        /// A link to its own destination. The key is its place on its screen.
        case link(key: [Identity])
        /// A binding opens and closes the screen.
        case bound(isOpen: () -> Bool, close: () -> Void)
        /// For all values of a type.
        case values(ObjectIdentifier)
    }
    let kind: Kind
    let destination: (AnyHashable?) -> Group
}

/// What a link needs to know of the navigation screen around it.
struct NavigationScreen {
    /// How long the place of the screen is. What follows is the place on it, which stays the same when a value opens a
    /// screen below.
    var base = 0
    var scope = ScreenScope()
    let push: ([Identity]) -> Void
    /// Goes back from the screen that a link pushed last.
    let pop: () -> Void
    let append: (AnyHashable) -> Void
}

/// The path of a stack, whatever its type.
struct PathAccess {
    let values: () -> [AnyHashable]
    let append: (AnyHashable) -> Void
    let keepFirst: (Int) -> Void

    @MainActor init(_ path: Binding<[AnyHashable]>) {
        values = { path.wrappedValue }
        append = { path.wrappedValue.append($0) }
        keepFirst = { path.wrappedValue.removeSubrange($0...) }
    }
    @MainActor init(_ path: Binding<NavigationPath>) {
        values = { path.wrappedValue.items.map(\.value) }
        append = { path.wrappedValue.items.append(.init(value: $0)) }
        keepFirst = { path.wrappedValue.items.removeSubrange($0...) }
    }
    @MainActor init<Data: RangeReplaceableCollection>(_ path: Binding<Data>) where Data.Element: Hashable {
        values = { path.wrappedValue.map { AnyHashable($0) } }
        append = { if let value = $0.base as? Data.Element { path.wrappedValue.append(value) } }
        keepFirst = { path.wrappedValue = Data(path.wrappedValue.prefix($0)) }
    }
}

/// What a stack remembers between builds.
@MainActor final class NavigationMemory {
    /// The types that a value link can open.
    fileprivate var types: Set<ObjectIdentifier> = []
    /// Each closes one screen above the root.
    fileprivate var closers: [() -> Void] = []
    /// The value of each screen that has been in front.
    fileprivate var seen: [Int: AnyHashable?] = [:]
    private var scopes: [(value: AnyHashable?, scope: ScreenScope)] = []

    /// A new screen starts without what the last one at its place had.
    fileprivate func scope(of value: AnyHashable?, at depth: Int) -> ScreenScope {
        if scopes.indices.contains(depth), scopes[depth].value == value { return scopes[depth].scope }
        scopes = scopes.prefix(depth) + [(value, ScreenScope())]
        return scopes[depth].scope
    }
    fileprivate func forget(above depth: Int) { scopes = Array(scopes.prefix(depth + 1)) }

    fileprivate weak var tree: ViewTree?

    fileprivate func close(from depth: Int, inPath count: Int) {
        tree?.isGoingBack = true
        // Screens that a value opened leave together, and those on top of them stay.
        if depth <= count { closers[depth - 1]() } else { for close in closers[(depth - 1)...].reversed() { close() } }
    }
}

extension ViewTree {
    fileprivate func offer(_ kind: Way.Kind, _ destination: @escaping (AnyHashable?) -> Group) {
        if screen != nil { reports.links.append(Way(kind: kind, destination: destination)) }
    }

    func link(
        _ label: Group, _ views: LabelMaker? = nil, opens destination: (() -> Group)? = nil, _ isOpen: Binding<Bool>? = nil, value: AnyHashable? = nil
    ) -> [Node] {
        guard let screen else {
            Host.unsupported = "NavigationLink needs a NavigationStack or NavigationView."
            return []
        }
        let tap: () -> Void
        if let destination, let isOpen {
            offer(.bound(isOpen: { isOpen.wrappedValue }, close: { isOpen.wrappedValue = false })) { _ in destination() }
            tap = { isOpen.wrappedValue = true }
        } else if let destination {
            let key = Array(path[screen.base...])
            offer(.link(key: key)) { _ in destination() }
            tap = { screen.push(key) }
        } else {
            tap = { if let value { screen.append(value) } }
        }
        // An `EmptyView` as label hides a link that only its binding opens.
        if case .ready(let nodes) = label.content, nodes.isEmpty { return [] }
        var nodes = render(Button.styled(role: nil, label: label, views, isLink: true, action: tap))
        if destination == nil, value == nil { for index in nodes.indices { nodes[index].disabled = true } }
        return nodes
    }

    /// The screens that values opened come first, then those that links and bindings opened.
    fileprivate func stack(
        _ root: Group, _ path: PathAccess, pushed: Binding<[[Identity]]>, _ memory: NavigationMemory, legacy: Bool = false
    ) -> [Node] {
        guard screen == nil else {
            Host.unsupported = "Nested navigation containers are unsupported."
            return []
        }
        let outerBars = hasBars
        defer { (screen, hasBars) = (nil, outerBars) }
        screen = NavigationScreen(push: { pushed.wrappedValue.append($0) }, pop: { pushed.wrappedValue.removeLast() }, append: { value in
            if memory.types.contains(ObjectIdentifier(type(of: value.base))) { path.append(value) }
        })
        hasBars = true
        memory.tree = self
        let values = path.values(), keys = pushed.wrappedValue
        var (ways, used, next, closers): ([Way], Set<Int>, Int, [() -> Void]) = ([], [], 0, [])
        var inherited = NavigationBarItem.TitleDisplayMode.automatic
        var (content, depth, value): (Group, Int, AnyHashable?) = (root, 0, nil)

        /// Finds what is on top of the screens built so far.
        func open() -> (Group, close: () -> Void)? {
            if depth < values.count {
                let (value, type) = (values[depth], ObjectIdentifier(type(of: values[depth].base)))
                let way = ways.first { if case .values(type) = $0.kind { true } else { false } }
                let group = way.map { way in Destination { way.destination(value) }.group }
                return (group ?? Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow).group, { [depth] in path.keepFirst(depth) })
            }
            if next < keys.count, let way = ways.last(where: { if case .link(keys[next]) = $0.kind { true } else { false } }) {
                next += 1
                return (Destination { way.destination(nil) }.group, { [next] in pushed.wrappedValue = Array(keys.prefix(next - 1)) })
            }
            for (index, way) in ways.enumerated() where !used.contains(index) {
                guard case .bound(let isOpen, let close) = way.kind, isOpen() else { continue }
                used.insert(index)
                return (Destination { way.destination(nil) }.group, close)
            }
            if next < keys.count { Host.unsupported = "The selected NavigationLink disappeared. Keep its identity stable until Back." }
            return nil
        }

        while true {
            let start = reports.end
            (screen!.base, screen!.scope) = (self.path.count + 2, memory.scope(of: value, at: depth))
            let nodes = render(Group { [content] in $0.render(content, at: .id(AnyHashable(value))) }, at: .screen(depth))
            ways += reports.removeLinks(since: start)
            var items = reports.removeBars(since: start)
            if depth == 0, let bar = environment.searchBar { items.append(bar.item) }
            if legacy && depth == 0 && nodes.count != 1 {
                Host.unsupported = "NavigationView needs a single root. Multiple columns are unsupported."
                return []
            }
            guard let (above, close) = open() else {
                memory.seen = memory.seen.filter { $0.key < depth }
                memory.seen[depth] = .some(value)
                memory.closers = closers
                memory.forget(above: depth)
                memory.types = Set(ways.compactMap { if case .values(let type) = $0.kind { type } else { nil } })
                let back = depth == 0 ? nil : { [depth] in memory.close(from: depth, inPath: values.count) }
                return [navigationColumn(for: nodes, items, inherited: inherited, back: back)]
            }
            inherited = displayMode(of: nodes) ?? inherited
            // Only the top screen is on show, so going Back makes the one below appear again. When several values open at
            // once, the screens between appear too.
            if depth >= values.count || memory.seen[depth] == .some(value) { reports.removeAppearing(since: start) }
            closers.append(close)
            depth += 1
            value = depth <= values.count ? values[depth - 1] : nil
            content = above.closing { [depth] in memory.close(from: depth, inPath: values.count) }
        }
    }
}

public struct NavigationStack: View {
    @State private var pushed: [[Identity]] = []
    @State private var values: [AnyHashable] = []
    @State private var memory = NavigationMemory()
    private let root: Group
    private var path: PathAccess?

    public init(@ViewBuilder root: () -> Group) { self.root = root() }
    public init(path: Binding<NavigationPath>, @ViewBuilder root: () -> Group) {
        (self.root, self.path) = (root(), PathAccess(path))
    }
    public init<Data: MutableCollection & RandomAccessCollection & RangeReplaceableCollection>(
        path: Binding<Data>, @ViewBuilder root: () -> Group
    ) where Data.Element: Hashable {
        (self.root, self.path) = (root(), PathAccess(path))
    }

    public var body: Group {
        return Group { $0.stack(root, path ?? PathAccess($values), pushed: $pushed, memory) }
    }
}

public struct NavigationView: View {
    @State private var pushed: [[Identity]] = []
    @State private var values: [AnyHashable] = []
    @State private var memory = NavigationMemory()
    private let content: Group

    public init(@ViewBuilder content: () -> Group) { self.content = content() }

    public var body: Group {
        return Group { $0.stack(content, PathAccess($values), pushed: $pushed, memory, legacy: true) }
    }
}

public struct NavigationLink: View, Primitive {
    public let body: Group

    private init(_ label: Group, _ views: LabelMaker?, _ isActive: Binding<Bool>? = nil, opens destination: @escaping () -> Group) {
        body = Group { $0.link(label, views, opens: destination, isActive) }
    }
    private init(_ title: some StringProtocol, _ isActive: Binding<Bool>? = nil, opens destination: @escaping () -> Group) {
        self.init(Text(String(title)).body, nil, isActive, opens: destination)
    }

    public init(@ViewBuilder destination: @escaping () -> Group, @ViewBuilder label: () -> Group) {
        self.init(label(), .anyViews, opens: destination)
    }
    @_disfavoredOverload public init(_ title: some StringProtocol, @ViewBuilder destination: @escaping () -> Group) {
        self.init(title, opens: destination)
    }
    public init(destination: some View, @ViewBuilder label: () -> Group) {
        self.init(label(), .anyViews, opens: { destination.group })
    }
    @_disfavoredOverload public init(_ title: some StringProtocol, destination: some View) {
        self.init(title, opens: { destination.group })
    }

    /// Without a value the link is there but disabled.
    public init<P: Hashable>(value: P?, @ViewBuilder label: () -> Group) {
        let (label, value) = (label(), value.map { AnyHashable($0) })
        body = Group { $0.link(label, .anyViews, value: value) }
    }
    @_disfavoredOverload public init<P: Hashable>(_ title: some StringProtocol, value: P?) {
        let (label, value) = (Text(String(title)).body, value.map { AnyHashable($0) })
        body = Group { $0.link(label, value: value) }
    }

    public init(isActive: Binding<Bool>, @ViewBuilder destination: @escaping () -> Group, @ViewBuilder label: () -> Group) {
        self.init(label(), .anyViews, isActive, opens: destination)
    }
    public init(destination: some View, isActive: Binding<Bool>, @ViewBuilder label: () -> Group) {
        self.init(label(), .anyViews, isActive, opens: { destination.group })
    }
    @_disfavoredOverload public init(_ title: some StringProtocol, isActive: Binding<Bool>, @ViewBuilder destination: @escaping () -> Group) {
        self.init(title, isActive, opens: destination)
    }
    @_disfavoredOverload public init(_ title: some StringProtocol, destination: some View, isActive: Binding<Bool>) {
        self.init(title, isActive, opens: { destination.group })
    }

    public init<V: Hashable>(
        tag: V, selection: Binding<V?>, @ViewBuilder destination: @escaping () -> Group, @ViewBuilder label: () -> Group
    ) {
        self.init(label(), .anyViews, Self.isOn(tag, selection), opens: destination)
    }
    public init<V: Hashable>(destination: some View, tag: V, selection: Binding<V?>, @ViewBuilder label: () -> Group) {
        self.init(label(), .anyViews, Self.isOn(tag, selection), opens: { destination.group })
    }
    @_disfavoredOverload public init<V: Hashable>(
        _ title: some StringProtocol, tag: V, selection: Binding<V?>, @ViewBuilder destination: @escaping () -> Group
    ) {
        self.init(title, Self.isOn(tag, selection), opens: destination)
    }
    @_disfavoredOverload public init<V: Hashable>(_ title: some StringProtocol, destination: some View, tag: V, selection: Binding<V?>) {
        self.init(title, Self.isOn(tag, selection), opens: { destination.group })
    }

    private static func isOn<V: Hashable>(_ tag: V, _ selection: Binding<V?>) -> Binding<Bool> {
        Binding(get: { selection.wrappedValue == tag }, set: { isOn in
            if isOn { selection.wrappedValue = tag } else if selection.wrappedValue == tag { selection.wrappedValue = nil }
        })
    }

    /// Only matters where a split view shows two columns.
    public func isDetailLink(_ isDetailLink: Bool) -> some View { self }
}

extension View {
    public func navigationDestination<D: Hashable>(for data: D.Type, @ViewBuilder destination: @escaping (D) -> Group) -> some View {
        offers { $0.offer(.values(ObjectIdentifier(D.self))) { ($0?.base as? D).map(destination) ?? Group([]) } }
    }
    public func navigationDestination(isPresented: Binding<Bool>, @ViewBuilder destination: @escaping () -> Group) -> some View {
        offers { $0.offer(.bound(isOpen: { isPresented.wrappedValue }, close: { isPresented.wrappedValue = false })) { _ in destination() } }
    }
    public func navigationDestination<D: Hashable>(item: Binding<D?>, @ViewBuilder destination: @escaping (D) -> Group) -> some View {
        offers {
            $0.offer(.bound(isOpen: { item.wrappedValue != nil }, close: { item.wrappedValue = nil })) { _ in
                item.wrappedValue.map(destination) ?? Group([])
            }
        }
    }

    private func offers(_ offer: @escaping (ViewTree) -> Void) -> Group {
        let group = group
        return Group { tree in
            offer(tree)
            return tree.render(group)
        }
    }
}
