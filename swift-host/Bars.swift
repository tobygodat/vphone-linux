/// Where an item goes in the bars of a navigation screen.
public struct ToolbarItemPlacement: Equatable, Sendable {
    enum Slot: String { case leading, title, trailing, bottom, keyboard }
    let slot: Slot
    let name: String

    public static let automatic = Self(slot: .trailing, name: "automatic")
    public static let principal = Self(slot: .title, name: "principal")
    public static let navigation = Self(slot: .leading, name: "navigation")
    public static let topBarLeading = Self(slot: .leading, name: "topBarLeading")
    public static let topBarTrailing = Self(slot: .trailing, name: "topBarTrailing")
    public static let navigationBarLeading = topBarLeading
    public static let navigationBarTrailing = topBarTrailing
    public static let primaryAction = Self(slot: .trailing, name: "primaryAction")
    public static let confirmationAction = Self(slot: .trailing, name: "confirmationAction")
    public static let cancellationAction = Self(slot: .leading, name: "cancellationAction")
    public static let destructiveAction = Self(slot: .trailing, name: "destructiveAction")
    public static let bottomBar = Self(slot: .bottom, name: "bottomBar")
    public static let status = Self(slot: .bottom, name: "status")
    /// On show while a field has the focus.
    public static let keyboard = Self(slot: .keyboard, name: "keyboard")
}

@MainActor public protocol ToolbarContent {
    associatedtype Body: ToolbarContent
    @ToolbarContentBuilder var body: Body { get }
}

/// The items of a tool bar, each with a place of its own that doesn't depend on the others.
public struct ToolbarItems: ToolbarContent {
    struct Item {
        let placement: ToolbarItemPlacement
        let content: Group
        var path: [Int] = []
        var isPlain = false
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

private extension ToolbarContent {
    var resolved: ToolbarItems { (self as? ToolbarItems) ?? (body as? ToolbarItems) ?? body.resolved }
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

@MainActor @resultBuilder public enum ToolbarContentBuilder {
    public static func buildExpression(_ content: some ToolbarContent) -> ToolbarItems { content.resolved }
    @_disfavoredOverload public static func buildExpression(_ view: some View) -> ToolbarItems {
        ToolbarItems(items: [.init(placement: .automatic, content: view.group, isPlain: true)])
    }
    public static func buildBlock(_ parts: ToolbarItems...) -> ToolbarItems {
        ToolbarItems(items: parts.enumerated().flatMap { index, part in part.at(index).items })
    }
    public static func buildOptional(_ part: ToolbarItems?) -> ToolbarItems { part ?? ToolbarItems(items: []) }
    public static func buildEither(first: ToolbarItems) -> ToolbarItems { first.at(0) }
    public static func buildEither(second: ToolbarItems) -> ToolbarItems { second.at(1) }
    public static func buildLimitedAvailability(_ part: some ToolbarContent) -> ToolbarItems { part.resolved }
}

/// Bars whose visibility an app can change.
public struct ToolbarPlacement: Hashable, Sendable {
    let name: String
    public static let automatic = Self(name: "automatic")
    public static let navigationBar = Self(name: "navigationBar")
    public static let tabBar = Self(name: "tabBar")
    public static let bottomBar = Self(name: "bottomBar")
    static let backButton = Self(name: "backButton")
}

/// What a view put in the bars of its navigation screen.
struct BarItem {
    let placement: ToolbarItemPlacement
    let nodes: [Node]
}

extension Node {
    /// Whether this view or one inside it hides the bar.
    func hides(_ bar: ToolbarPlacement) -> Bool {
        hiddenBars.contains(bar) || (children ?? []).contains { $0.hides(bar) }
    }

    /// A bar's items. Those on one side share a background, except a confirming one, which has its own color.
    static func bar(_ items: [BarItem], _ slots: [ToolbarItemPlacement.Slot]) -> [Node] {
        var result: [Node] = []
        for slot in slots {
            // Items without a placement stand left of the other trailing ones.
            let here = items.filter { $0.placement.slot == slot }
            let shared = here.filter { $0.placement == .automatic } + here.filter { $0.placement != .automatic && $0.placement != .confirmationAction }
            for (group, isProminent) in [(shared, false), (here.filter { $0.placement == .confirmationAction }, true)] where !group.isEmpty {
                var node = Node(kind: "row", children: group.flatMap(\.nodes))
                node.slot = slot.rawValue
                node.isProminent = isProminent
                result.append(node)
            }
        }
        return result
    }
}

extension View {
    public func toolbar(@ToolbarContentBuilder content: () -> ToolbarItems) -> some View {
        let (items, group) = (content().items, group)
        return Group { tree in
            @MainActor func render(_ item: ToolbarItems.Item) -> [Node] { tree.render(item.content, id: item.path) }
            guard tree.hasBars else {
                // No bar belongs to this screen, so its controls go above the content.
                var (leading, trailing): ([Node], [Node]) = ([], [])
                for item in items {
                    let nodes = item.isPlain ? render(ToolbarItems.Item(placement: item.placement, content: item.content.padding(8).group, path: item.path))
                        : render(item)
                    if item.placement.slot == .leading { leading += nodes } else { trailing += nodes }
                }
                let row = Node(kind: "row", children: leading + [Node(kind: "spacer")] + trailing, gap: 8, rowAlignment: .center)
                var column = Node(kind: "column", children: [row] + tree.render(beside: group), gap: 8, alignment: .leading)
                column.isToolbar = true
                return [column]
            }
            let nodes = tree.render(beside: group)
            if items.contains(where: { $0.placement == .keyboard }) { tree.focusChange.read() }
            for item in items where item.placement != .keyboard || tree.focus != nil {
                let built = render(item)
                tree.reports.bars.append(BarItem(placement: item.placement, nodes: built))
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

extension View {
    /// Views inside read the scheme. The drawing stays light.
    public func preferredColorScheme(_ scheme: ColorScheme?) -> some View {
        group.environment { $0.colorScheme = scheme ?? $0.colorScheme }
    }
}
