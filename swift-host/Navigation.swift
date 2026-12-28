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
    /// The value of each screen whose `onAppear` ran last, by depth.
    fileprivate var onShow: [Int: AnyHashable?] = [:]
    private var scopes: [(value: AnyHashable?, scope: ScreenScope)] = []

    /// A new screen starts without what the last one at its place had.
    fileprivate func scope(of value: AnyHashable?, at depth: Int) -> ScreenScope {
        if scopes.indices.contains(depth), scopes[depth].value == value { return scopes[depth].scope }
        scopes = scopes.prefix(depth) + [(value, ScreenScope())]
        return scopes[depth].scope
    }
    fileprivate func forget(above depth: Int) { scopes = Array(scopes.prefix(depth + 1)) }

    fileprivate weak var tree: ViewTree?

    /// The last column of a split view is built behind the others until it is in front. When it leaves, it is built once
    /// more, so that its views see what changed.
    fileprivate enum Detail { case behind, front, leaving, gone }
    fileprivate var detail = Detail.behind

    fileprivate func close(from depth: Int, inPath path: Range<Int>) {
        // A split view goes back by changing a selection, which `onChange` hears of first.
        tree?.isGoingBack = depth > path.lowerBound
        // Screens that a value opened leave together, and those on top of them stay.
        if path.contains(depth - 1) { closers[depth - 1]() } else { for close in closers[(depth - 1)...].reversed() { close() } }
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
            // Without a stack around it, iOS draws the link and doesn't let it open.
            if case .ready(let nodes) = label.content, nodes.isEmpty { return [] }
            var nodes = render(Button.styled(role: nil, label: label, views, isLink: true, action: {}))
            for index in nodes.indices { nodes[index].disabled = true }
            return nodes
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
            tap = { if let value, screen.column?.select?(value) != true { screen.append(value) } }
        }
        // An `EmptyView` as label hides a link that only its binding opens.
        if case .ready(let nodes) = label.content, nodes.isEmpty { return [] }
        var nodes = render(Button.styled(role: nil, label: label, views, isLink: true, action: tap))
        if destination == nil, value == nil { for index in nodes.indices { nodes[index].disabled = true } }
        return nodes
    }

    /// The screens that values opened come first, then those that links and bindings opened.
    func stack(
        _ root: Group, _ path: PathAccess, pushed: Binding<[[Identity]]>, _ memory: NavigationMemory, legacy: Bool = false,
        columns: [() -> Group] = [], front: Binding<Int>? = nil, again: @escaping () -> Void = {}
    ) -> [Node] {
        let outer = screen
        guard outer == nil || outer?.column?.holdsStack == false && columns.isEmpty else {
            Host.unsupported = "Nested navigation containers are unsupported."
            return []
        }
        let outerBars = hasBars
        defer {
            (screen, hasBars) = (outer, outerBars)
            screen?.column?.holdsStack = true
        }
        screen = NavigationScreen(push: { pushed.wrappedValue.append($0) }, pop: { pushed.wrappedValue.removeLast() }, append: { value in
            if memory.types.contains(ObjectIdentifier(type(of: value.base))) { path.append(value) }
        })
        hasBars = true
        // A new stack appears before its root, and later after it.
        if memory.tree == nil { choices += 1 }
        memory.tree = self
        let values = path.values(), keys = pushed.wrappedValue
        // How many columns of a split view are on top of the first one.
        var over = 0, isDue = false
        var (ways, used, next, closers): ([Way], Set<Int>, Int, [() -> Void]) = ([], [], 0, [])
        var inherited = NavigationBarItem.TitleDisplayMode.automatic
        var (content, depth, value): (Group, Int, AnyHashable?) = (root, 0, nil)
        var (onShow, covered): ([Int: AnyHashable?], [[Reporter]]) = ([:], [])
        let firstReport = reports.end

        /// Another value at a place on show takes over from the last one without `onAppear` or `onDisappear`.
        func show() {
            onShow[depth] = .some(value)
            if let last = memory.onShow[depth], last != value { replacedScreens.insert(self.path + [.screen(depth)]) }
        }

        while true {
            let start = reports.end
            (screen!.base, screen!.scope) = (self.path.count + 2, memory.scope(of: value, at: depth))
            screen!.column = depth == over && depth <= columns.count && !columns.isEmpty
                ? SplitColumn(back: depth == 0 ? nil : { [depth, over] in memory.close(from: depth, inPath: over..<over + values.count) }) : nil
            let nodes = render(Group { [content] in $0.render(content, at: .id(AnyHashable(value))) }, at: .screen(depth))
            ways += reports.removeLinks(since: start)
            var items = reports.removeBars(since: start)
            if depth == 0, let bar = environment.searchBar { items.append(bar.item) }
            if legacy && depth == 0 && nodes.count != 1 {
                Host.unsupported = "NavigationView needs a single root. Multiple columns are unsupported."
                return []
            }
            // What is on top of the screens built so far. Swift 6.2 can't compile this as a local function.
            var opened: (Group, close: () -> Void)?
            let column = screen!.column
            if let column, depth < columns.count, column.deselect != nil || front.map({ $0.wrappedValue > depth }) == true {
                over += 1
                opened = (Destination(content: columns[depth]).group, { [depth] in
                    column.deselect?()
                    if let front, front.wrappedValue > depth { front.wrappedValue = depth }
                })
            } else if depth - over < values.count {
                let index = depth - over
                let (value, type) = (values[index], ObjectIdentifier(type(of: values[index].base)))
                let way = ways.first { if case .values(type) = $0.kind { true } else { false } }
                let group = way.map { way in Destination { way.destination(value) }.group }
                opened = (group ?? Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow).group, { path.keepFirst(index) })
            } else if next < keys.count, let way = ways.last(where: { if case .link(keys[next]) = $0.kind { true } else { false } }) {
                next += 1
                opened = (Destination { way.destination(nil) }.group, { [next] in pushed.wrappedValue = Array(keys.prefix(next - 1)) })
            } else {
                for (index, way) in ways.enumerated() where !used.contains(index) {
                    guard case .bound(let isOpen, let close) = way.kind, isOpen() else { continue }
                    used.insert(index)
                    opened = (Destination { way.destination(nil) }.group, close)
                    break
                }
                if opened == nil, next < keys.count {
                    Host.unsupported = "The selected NavigationLink disappeared. Keep its identity stable until Back."
                }
            }
            guard let (above, close) = opened else {
                memory.seen = memory.seen.filter { $0.key < depth }
                memory.seen[depth] = .some(value)
                show()
                memory.onShow = onShow
                // The top screen appears first, then the others from the root up.
                let top = reports.added(since: start).appearing
                reports.removeAppearing(since: firstReport)
                reports.appearing += covered.reversed().joined() + top
                memory.closers = closers
                memory.forget(above: depth)
                memory.types = Set(ways.compactMap { if case .values(let type) = $0.kind { type } else { nil } })
                if let detail = columns.last {
                    switch memory.detail {
                    case _ where over == columns.count: memory.detail = .front
                    case .front: (memory.detail, isDue) = (.leaving, true)
                    case .leaving: memory.detail = .gone
                    default: break
                    }
                    if depth == over, memory.detail == .behind || memory.detail == .leaving {
                        screen!.column = SplitColumn()
                        _ = hiding(unless: { false }, hasAppeared: { true }) {
                            render(Group { $0.render(Destination(content: detail).group.closing {}, at: .id(AnyHashable(AnyHashable?.none))) }, at: .screen(columns.count))
                        }
                    }
                }
                if isDue { _ = render(Group([]), onAppear: again) }
                let back = depth == 0 ? outer?.column?.back : { [depth, over] in memory.close(from: depth, inPath: over..<over + values.count) }
                if column?.holdsStack == true { return nodes }
                return [navigationColumn(for: nodes, items, inherited: inherited, back: back)]
            }
            inherited = displayMode(of: nodes) ?? inherited
            // Only the top screen is on show, so going Back makes the one below appear again. When several values open at
            // once, the screens between appear too.
            if depth - over >= values.count || memory.seen[depth] == .some(value) {
                reports.removeAppearing(since: start)
            } else {
                show()
                // A column below the first one in front appears once, and leaves at once.
                if depth < over { (memory.seen[depth], isDue) = (.some(value), true) }
                covered.append(reports.added(since: start).appearing)
            }
            closers.append(close)
            depth += 1
            value = depth > over && depth - over <= values.count ? values[depth - over - 1] : nil
            content = above.closing { [depth, over] in memory.close(from: depth, inPath: over..<over + values.count) }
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

    init(_ label: Group, _ views: LabelMaker?, _ isActive: Binding<Bool>? = nil, opens destination: @escaping () -> Group) {
        body = Group { $0.link(label, views, opens: destination, isActive) }
    }
    init(_ label: Group, _ views: LabelMaker?, value: AnyHashable?) { body = Group { $0.link(label, views, value: value) } }
    private init(_ title: some StringProtocol, _ isActive: Binding<Bool>? = nil, opens destination: @escaping () -> Group) {
        self.init(Text(String(title)).body, nil, isActive, opens: destination)
    }

    @_disfavoredOverload public init(_ title: some StringProtocol, @ViewBuilder destination: @escaping () -> Group) {
        self.init(title, opens: destination)
    }
    @_disfavoredOverload public init(_ title: some StringProtocol, destination: some View) {
        self.init(title, opens: { destination.group })
    }

    /// Without a value the link is there but disabled.
    @_disfavoredOverload public init<P: Hashable>(_ title: some StringProtocol, value: P?) {
        self.init(Text(String(title)).body, nil, value: value.map { AnyHashable($0) })
    }

    @_disfavoredOverload public init(_ title: some StringProtocol, isActive: Binding<Bool>, @ViewBuilder destination: @escaping () -> Group) {
        self.init(title, isActive, opens: destination)
    }
    @_disfavoredOverload public init(_ title: some StringProtocol, destination: some View, isActive: Binding<Bool>) {
        self.init(title, isActive, opens: { destination.group })
    }

    @_disfavoredOverload public init<V: Hashable>(
        _ title: some StringProtocol, tag: V, selection: Binding<V?>, @ViewBuilder destination: @escaping () -> Group
    ) {
        self.init(title, Self.isOn(tag, selection), opens: destination)
    }
    @_disfavoredOverload public init<V: Hashable>(_ title: some StringProtocol, destination: some View, tag: V, selection: Binding<V?>) {
        self.init(title, Self.isOn(tag, selection), opens: { destination.group })
    }

    static func isOn<V: Hashable>(_ tag: V, _ selection: Binding<V?>) -> Binding<Bool> {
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
