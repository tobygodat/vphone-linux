public enum VerticalEdge: Int8, Hashable, Sendable, CaseIterable {
    case top, bottom

    public struct Set: OptionSet, Sendable {
        public let rawValue: Int8
        public init(rawValue: Int8) { self.rawValue = rawValue }
        public static let top = Set(rawValue: 1)
        public static let bottom = Set(rawValue: 2)
        public static let all: Set = [.top, .bottom]
    }
}

public enum HorizontalEdge: Int8, Hashable, Sendable, CaseIterable { case leading, trailing }
public enum Visibility: Hashable, Sendable, CaseIterable { case automatic, visible, hidden }
public enum Prominence: Hashable, Sendable { case standard, increased }

/// What a view asks of the list row that it is in. The innermost request wins.
struct RowTraits {
    enum Part: String { case header, footer }

    var part: Part?
    var isProminent = false
    var insets: [Double?] = [nil, nil, nil, nil]
    var separators: [VerticalEdge: Visibility] = [:]
    var separatorTints: [VerticalEdge: Color] = [:]
    /// Lines above and below the section that the row is in.
    var sectionLines: [VerticalEdge: Visibility] = [:]
    var background: [Node]?
    var spacing: Double?
    /// Names the row while it shows its swipe actions.
    var place: [Identity] = []
    var actions: [HorizontalEdge: [Node]] = [:]
    /// The side on which the row shows its actions now.
    var opened: HorizontalEdge?
    var edits: (rows: RowEdits, offset: Int)?
    var staysPut = false
    var keeps = false
    /// The round sign before a row that is being edited: `remove`, `picked` or `open`.
    var mark: String?
    var isPicked = false
    var hasHandle = false
    /// Makes the header of a section that closes into a button, in the sidebar style.
    var folding: ((Node) -> Node)?
}

struct ListTraits {
    var style: String?
    var isForm = false
    var hidesBackground = false
    var rowSpacing: Double?
    var sectionSpacing: Double?
    /// Space around the content in the place of the style's own: above, leading, below and trailing.
    var margins: [Double?] = [nil, nil, nil, nil]
    var minRow: Double?
    var minHeader: Double?
}

private final class RowNote: Note {
    let traits: RowTraits
    init(_ traits: RowTraits) { self.traits = traits }
    override func json() throws -> String { try traits.json() }
}

private final class ListNote: Note, RowMeasuring {
    let traits: ListTraits
    init(_ traits: ListTraits) { self.traits = traits }
    override func json() -> String { traits.json }
    @MainActor func box(_ node: Node, _ face: Typeface, in measurer: Measurer) -> Sized {
        ListBox(node, face, in: measurer)
    }
}

/// What a `ForEach` can do with its rows. Rows can move only among those that share this object.
final class RowEdits: RowMarking {
    var delete: (([Int]) -> Void)?
    var move: (([Int], Int) -> Void)?

    fileprivate init(_ other: RowEdits?) { (delete, move) = (other?.delete, other?.move) }

    func mark(_ nodes: [Node], _ offset: Int, at place: [Identity]) -> [Node] {
        nodes.enumerated().map { index, node in
            var node = node
            node.changeRow { row in
                row.edits = row.edits ?? (self, offset)
                if row.place.isEmpty { row.place = place + [.position(index)] }
                guard let delete, !row.keeps, row.actions[.trailing] == nil else { return }
                row.actions[.trailing] = [Node(kind: "button", title: "Delete", tint: .red, tap: { delete([offset]) })]
            }
            return node
        }
    }
}

extension Node {
    /// What stands for this header or footer while it is out of view.
    var partNote: Note? {
        guard let part = rowTraits?.part else { return nil }
        var traits = RowTraits()
        traits.part = part
        return RowNote(traits)
    }
    /// Whether its views are rows of the list around it: a section, or a disclosure group with its button.
    var holdsRows: Bool { isSection || isDisclosure && children != nil }
    var rowTraits: RowTraits? { (row as? RowNote)?.traits }
    var listTraits: ListTraits? { (list as? ListNote)?.traits }

    mutating func changeRow(_ change: (inout RowTraits) -> Void) {
        var traits = rowTraits ?? RowTraits()
        change(&traits)
        row = RowNote(traits)
    }

    /// Changes this list, or the lists inside this view that the app put the modifier around.
    fileprivate mutating func changeLists(_ change: (inout ListTraits) -> Void) {
        if isList {
            var traits = listTraits ?? ListTraits()
            change(&traits)
            list = ListNote(traits)
        } else if let children {
            self.children = children.map {
                var child = $0
                child.changeLists(change)
                return child
            }
        }
    }

    /// Makes buttons of the headers of sections that close, in the lists of the sidebar style in this view.
    fileprivate mutating func foldSections() {
        guard !isList || listTraits?.style == "sidebar" else { return }
        children = children?.map {
            var child = $0
            if isList || isSection { child = child.rowTraits?.folding?(child) ?? child }
            if !isList || child.isSection { child.foldSections() }
            return child
        }
    }

    /// Changes the margins of this list or scroll view, or of those inside this view.
    fileprivate mutating func changeMargins(_ change: (inout [Double?]) -> Void) {
        if isList {
            changeLists { change(&$0.margins) }
        } else if scrollAxes != nil {
            var margins = margins
            change(&margins)
            list = MarginNote(margins)
        } else if let children {
            self.children = children.map {
                var child = $0
                child.changeMargins(change)
                return child
            }
        }
    }

    /// The rows of the lists inside, without headers and footers.
    fileprivate func rows(inList: Bool = false) -> [Node] {
        guard let children else { return inList ? [self] : [] }
        if isList || inList && holdsRows { return children.filter { $0.rowTraits?.part == nil }.flatMap { $0.rows(inList: true) } }
        return inList ? [self] : children.flatMap { $0.rows() }
    }

    fileprivate func opening(_ place: [Identity]?, _ edge: HorizontalEdge) -> Node {
        if holdsRows {
            var section = self
            section.children = children?.map { $0.opening(place, edge) }
            return section
        }
        guard let place, let row = rowTraits, row.place == place, let actions = row.actions[edge] else { return self }
        var content = self
        content.row = nil
        var opened = Node(kind: "row", children: edge == .leading ? actions + [content] : [content] + actions, ordered: true)
        opened.changeRow {
            $0 = row
            $0.opened = edge
        }
        (opened.cell, opened.appears) = (content.cell, content.appears)
        return opened
    }
}

/// The one row that shows its swipe actions. Any other action closes it, as a touch does.
@MainActor final class OpenRow: Source, RowActing {
    static func of(_ tree: ViewTree) -> OpenRow {
        if let row = tree.rowActions as? OpenRow { return row }
        let row = OpenRow()
        tree.rowActions = row
        return row
    }

    private var place: [Identity]?
    private var edge = HorizontalEdge.trailing

    func close() { if place != nil { set(nil, .trailing) } }

    private func set(_ place: [Identity]?, _ edge: HorizontalEdge) {
        (self.place, self.edge) = (place, edge)
        changed()
    }

    fileprivate func show(in rows: [Node]) -> [Node] {
        read()
        return place == nil ? rows : rows.map { $0.opening(place, edge) }
    }

    private static func row(with target: String, in tree: [Node]) throws(ListFailure) -> Node {
        let found = tree.flatMap { $0.rows() }.filter { row in
            row.leaves().contains { $0.identifier == target || $0.shows(target) || $0.title == target }
        }
        guard found.count == 1 else { throw ListFailure("Expected one list row with \(target.debugDescription), found \(found.count)") }
        return found[0]
    }

    /// Runs `["swipe", row, "left" or "right"]` or `["move", row, other row]`. Returns why it can't.
    func perform(_ step: [String], in tree: [Node]) -> String? {
        do throws(ListFailure) {
            let row = try Self.row(with: step[1], in: tree).rowTraits
            guard step[0] == "move" else {
                let edge = step[2] == "left" ? HorizontalEdge.trailing : .leading
                guard let row, row.actions[edge]?.isEmpty == false else {
                    return "\(step[1].debugDescription) has no actions when swiped \(step[2])"
                }
                set(row.place, edge)
                return nil
            }
            let other = try Self.row(with: step[2], in: tree).rowTraits
            guard let edits = row?.edits, let end = other?.edits, edits.rows === end.rows, let move = edits.rows.move, row?.staysPut != true else {
                return "\(step[1].debugDescription) can't move to \(step[2].debugDescription). Both need the same ForEach with onMove"
            }
            close()
            if edits.offset != end.offset { move([edits.offset], end.offset > edits.offset ? end.offset + 1 : end.offset) }
            return nil
        } catch {
            return error.text
        }
    }
}

private struct ListFailure: Error {
    let text: String
    init(_ text: String) { self.text = text }
}

private struct MinRowKey: EnvironmentKey { static let defaultValue: Double? = nil }
private struct MinHeaderKey: EnvironmentKey { static let defaultValue: Double? = nil }

extension EnvironmentValues {
    public var defaultMinListRowHeight: Double {
        get { self[MinRowKey.self] ?? ListBox.row }
        set { self[MinRowKey.self] = newValue }
    }
    public var defaultMinListHeaderHeight: Double? {
        get { self[MinHeaderKey.self] }
        set { self[MinHeaderKey.self] = newValue }
    }
}

public struct ContentMarginPlacement: Hashable, Sendable {
    private let id: Int
    public static let automatic = Self(id: 0), scrollContent = Self(id: 1), scrollIndicators = Self(id: 2)
}

public struct List: View, Primitive {
    public let body: Group

    public init(@ViewBuilder content: () -> Group) { body = Self.make(content()) }
    private init(_ picks: Picks?, _ content: Group) { body = Self.make(content, picks: picks) }

    /// Tapping a row selects its tag, or its ID in a `ForEach`. A nil binding selects nothing.
    public init<Value: Hashable>(selection: Binding<Value?>?, @ViewBuilder content: () -> Group) {
        self.init(selection.map { Picks($0) }, content())
    }
    /// Several rows can be selected in edit mode.
    public init<Value: Hashable>(selection: Binding<Set<Value>>?, @ViewBuilder content: () -> Group) {
        self.init(selection.map { Picks($0) }, content())
    }
    public init<Data: RandomAccessCollection, Value: Hashable>(
        _ data: Data, selection: Binding<Value?>?, @ViewBuilder rowContent: @escaping (Data.Element) -> Group
    ) where Data.Element: Identifiable {
        self.init(selection: selection) { ForEach(data, content: rowContent) }
    }
    public init<Data: RandomAccessCollection, Value: Hashable>(
        _ data: Data, selection: Binding<Set<Value>>?, @ViewBuilder rowContent: @escaping (Data.Element) -> Group
    ) where Data.Element: Identifiable {
        self.init(selection: selection) { ForEach(data, content: rowContent) }
    }
    public init<Data: RandomAccessCollection, ID: Hashable, Value: Hashable>(
        _ data: Data, id: KeyPath<Data.Element, ID>, selection: Binding<Value?>?, @ViewBuilder rowContent: @escaping (Data.Element) -> Group
    ) {
        self.init(selection: selection) { ForEach(data, id: id, content: rowContent) }
    }
    public init<Data: RandomAccessCollection, ID: Hashable, Value: Hashable>(
        _ data: Data, id: KeyPath<Data.Element, ID>, selection: Binding<Set<Value>>?, @ViewBuilder rowContent: @escaping (Data.Element) -> Group
    ) {
        self.init(selection: selection) { ForEach(data, id: id, content: rowContent) }
    }

    public init(_ data: Range<Int>, @ViewBuilder rowContent: @escaping (Int) -> Group) {
        self.init { ForEach(data, content: rowContent) }
    }

    public init<Data: RandomAccessCollection>(
        _ data: Data, @ViewBuilder rowContent: @escaping (Data.Element) -> Group
    ) where Data.Element: Identifiable {
        self.init { ForEach(data, content: rowContent) }
    }

    public init<Data: RandomAccessCollection, ID: Hashable>(
        _ data: Data, id: KeyPath<Data.Element, ID>, @ViewBuilder rowContent: @escaping (Data.Element) -> Group
    ) {
        self.init { ForEach(data, id: id, content: rowContent) }
    }

    /// Rows that open to show their `children`. Those whose children are nil have no button.
    public init<Data: RandomAccessCollection>(
        _ data: Data, children: KeyPath<Data.Element, Data?>, @ViewBuilder rowContent: @escaping (Data.Element) -> Group
    ) where Data.Element: Identifiable {
        self.init { OutlineGroup(data, children: children, content: rowContent) }
    }
    public init<Data: RandomAccessCollection, ID: Hashable>(
        _ data: Data, id: KeyPath<Data.Element, ID>, children: KeyPath<Data.Element, Data?>, @ViewBuilder rowContent: @escaping (Data.Element) -> Group
    ) {
        self.init { OutlineGroup(data, id: id, children: children, content: rowContent) }
    }
    public init<Data: RandomAccessCollection, Value: Hashable>(
        _ data: Data, children: KeyPath<Data.Element, Data?>, selection: Binding<Value?>?, @ViewBuilder rowContent: @escaping (Data.Element) -> Group
    ) where Data.Element: Identifiable {
        self.init(selection: selection) { OutlineGroup(data, children: children, content: rowContent) }
    }
    public init<Data: RandomAccessCollection, Value: Hashable>(
        _ data: Data, children: KeyPath<Data.Element, Data?>, selection: Binding<Set<Value>>?, @ViewBuilder rowContent: @escaping (Data.Element) -> Group
    ) where Data.Element: Identifiable {
        self.init(selection: selection) { OutlineGroup(data, children: children, content: rowContent) }
    }
    public init<Data: RandomAccessCollection, ID: Hashable, Value: Hashable>(
        _ data: Data, id: KeyPath<Data.Element, ID>, children: KeyPath<Data.Element, Data?>, selection: Binding<Value?>?,
        @ViewBuilder rowContent: @escaping (Data.Element) -> Group
    ) {
        self.init(selection: selection) { OutlineGroup(data, id: id, children: children, content: rowContent) }
    }
    public init<Data: RandomAccessCollection, ID: Hashable, Value: Hashable>(
        _ data: Data, id: KeyPath<Data.Element, ID>, children: KeyPath<Data.Element, Data?>, selection: Binding<Set<Value>>?,
        @ViewBuilder rowContent: @escaping (Data.Element) -> Group
    ) {
        self.init(selection: selection) { OutlineGroup(data, id: id, children: children, content: rowContent) }
    }

    fileprivate static func make(_ content: Group, isForm: Bool = false, picks: Picks? = nil) -> Group {
        Group { tree in
            let spot = tree.scrollSpot()
            #if VPHONE_EVENTUALLY
            Panner.watch(spot, in: tree)
            #endif
            let outer = tree.section
            tree.section = { title, rows in
                var title = title
                title?.changeRow { $0.part = .header }
                return Node(kind: "column", children: (title.map { [$0] } ?? []) + rows, alignment: .leading, isSection: true, ordered: true)
            }
            defer { tree.section = outer }
            let select = tree.screen?.column?.select
            if let picks {
                tree.screen?.column?.select = { value in
                    guard ObjectIdentifier(type(of: value.base)) == picks.type else { return false }
                    picks.pick(value, false)
                    return true
                }
                if tree.screen?.column != nil, !picks.isEmpty() { tree.reports.links.append(Way(kind: .selection(deselect: picks.deselect)) { _ in Group([]) }) }
            }
            var rows = Windows.rows(in: tree, spot) { tree.render(content) }
            tree.screen?.column?.select = select
            if rows.contains(where: { $0.holdsRows || $0.row != nil }) { rows = OpenRow.of(tree).show(in: rows) }
            let isEditing = EditState.mode(in: tree).wrappedValue.isEditing
            if let clear = picks?.clear { EditState.of(tree).clear = clear }
            if isEditing || picks != nil { rows = rows.map { $0.edited(isEditing, picks) } }
            var list = Node(kind: "column", children: rows, alignment: .leading, isList: true, ordered: true, extras: NodeExtrasBox(NodeExtras(spot: spot)))
            let (minRow, minHeader) = (tree.environment[MinRowKey.self], tree.environment[MinHeaderKey.self])
            list.changeLists { ($0.isForm, $0.minRow, $0.minHeader) = (isForm, minRow, minHeader) }
            return [list]
        }
    }
}

public struct Form: View, Primitive {
    public let body: Group
    public init(@ViewBuilder content: () -> Group) { body = List.make(content(), isForm: true) }
}

/// In a list, its rows with a header above and a footer below. Elsewhere, all of them one after another.
public struct Section: View, Primitive {
    public let body: Group

    private init(_ content: Group, _ header: Group? = nil, _ footer: Group? = nil) {
        body = Group { tree in
            @MainActor func part(_ group: Group?, _ part: RowTraits.Part) -> [Node] {
                guard let group else { return [] }
                return tree.render(group, at: .position(part == .header ? 1 : 2)).map { node in
                    var node = node
                    node.changeRow { $0.part = part }
                    return node
                }
            }
            let header = part(header, .header)
            // An inline picker is a section of its own, unless it is in one already.
            let rows = tree.render(content, at: .position(0)).flatMap { node in
                guard node.isSection, let children = node.children else { return [node] }
                return children.map { child in
                    var child = child
                    child.changeRow { $0.part = nil }
                    return child
                }
            }
            return [Node(kind: "column", children: header + rows + part(footer, .footer), alignment: .leading, isSection: true, ordered: true)]
        }
    }

    public init(@ViewBuilder content: () -> Group) { self.init(content()) }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, @ViewBuilder content: () -> Group) {
        self.init(content(), Text(String(title)).body)
    }
    public init(_ title: Text, @ViewBuilder content: () -> Group) { self.init(content(), title.body) }
    public init(@ViewBuilder content: () -> Group, @ViewBuilder header: () -> Group) { self.init(content(), header()) }
    public init(@ViewBuilder content: () -> Group, @ViewBuilder footer: () -> Group) { self.init(content(), nil, footer()) }
    public init(@ViewBuilder content: () -> Group, @ViewBuilder header: () -> Group, @ViewBuilder footer: () -> Group) {
        self.init(content(), header(), footer())
    }
    /// Its rows leave the list while it is closed. Only the sidebar style shows a button to close and open it, as on iOS.
    public init(isExpanded: Binding<Bool>, @ViewBuilder content: () -> Group, @ViewBuilder header: () -> Group) {
        let content = content()
        self.init(Group { isExpanded.wrappedValue ? $0.render(content) : [] }, header().modify { node in
            node.changeRow { $0.folding = { Self.fold($0, isExpanded) } }
        })
    }
    @_disfavoredOverload public init(_ title: some StringProtocol, isExpanded: Binding<Bool>, @ViewBuilder content: () -> Group) {
        self.init(isExpanded: isExpanded, content: content) { Text(String(title)) }
    }
    private static func fold(_ header: Node, _ isExpanded: Binding<Bool>) -> Node {
        guard !header.holdsControl else { return header }
        var label = header
        (label.row, label.cell, label.appears) = (nil, nil, nil)
        let sign = Image(systemName: isExpanded.wrappedValue ? "chevron.down" : "chevron.right").font(.footnote.weight(.semibold))
        let row = Node(kind: "row", children: [label, Node(kind: "spacer")] + sign.foregroundStyle(Color.accentColor).group.finished, ordered: true)
        guard var button = Node.control("button", holding: [row]) else { return header }
        (button.value, button.tap) = (nil, { isExpanded.wrappedValue.toggle() })
        (button.row, button.cell, button.appears) = (header.row, header.cell, header.appears)
        button.changeRow { $0.folding = nil }
        return button
    }
    public init(header: some View, footer: some View, @ViewBuilder content: () -> Group) {
        self.init(content(), header.group, footer.group)
    }
    public init(header: some View, @ViewBuilder content: () -> Group) { self.init(content(), header.group) }
    public init(footer: some View, @ViewBuilder content: () -> Group) { self.init(content(), nil, footer.group) }
}

public protocol ListStyle: Sendable { var _name: String { get } }
public struct DefaultListStyle: ListStyle { public init() {}; public var _name: String { "insetGrouped" } }
public struct PlainListStyle: ListStyle { public init() {}; public var _name: String { "plain" } }
public struct InsetListStyle: ListStyle { public init() {}; public var _name: String { "inset" } }
public struct GroupedListStyle: ListStyle { public init() {}; public var _name: String { "grouped" } }
public struct InsetGroupedListStyle: ListStyle { public init() {}; public var _name: String { "insetGrouped" } }
public struct SidebarListStyle: ListStyle { public init() {}; public var _name: String { "sidebar" } }

extension ListStyle where Self == DefaultListStyle { public static var automatic: Self { Self() } }
extension ListStyle where Self == PlainListStyle { public static var plain: Self { Self() } }
extension ListStyle where Self == InsetListStyle { public static var inset: Self { Self() } }
extension ListStyle where Self == GroupedListStyle { public static var grouped: Self { Self() } }
extension ListStyle where Self == InsetGroupedListStyle { public static var insetGrouped: Self { Self() } }
extension ListStyle where Self == SidebarListStyle { public static var sidebar: Self { Self() } }

public struct ListSectionSpacing: Sendable {
    let points: Double?
    public static let `default` = Self(points: nil)
    public static let compact = Self(points: 12)
    public static func custom(_ spacing: Double) -> Self { Self(points: spacing) }
}

extension View {
    private func lists(_ change: @escaping (inout ListTraits) -> Void) -> Group { modify { $0.changeLists(change) } }
    /// Traits of a section are those of its rows.
    fileprivate func rows(_ change: @escaping (inout RowTraits) -> Void) -> Group {
        modify { node in
            if node.isSection, let children = node.children {
                node.children = children.map {
                    var child = $0
                    if child.rowTraits?.part == nil { child.changeRow(change) }
                    return child
                }
            } else {
                node.changeRow(change)
            }
        }
    }

    public func listStyle(_ style: some ListStyle) -> some View {
        let name = style._name
        return modify { node in
            node.changeLists { $0.style = $0.style ?? name }
            if name == "sidebar" { node.foldSections() }
        }
    }
    public func scrollContentBackground(_ visibility: Visibility) -> some View {
        lists { $0.hidesBackground = $0.hidesBackground || visibility == .hidden }
    }
    public func listRowSpacing(_ spacing: CGFloat?) -> some View {
        let gap = spacing.map { Double($0) }
        return lists { $0.rowSpacing = $0.rowSpacing ?? gap }
    }

    /// The margin nearest to the list or scroll view counts. The host draws no scroll indicators, so theirs change nothing.
    public func contentMargins(_ edges: Edge.Set = .all, _ insets: EdgeInsets, for placement: ContentMarginPlacement = .automatic) -> some View {
        margins(edges, [insets.top, insets.leading, insets.bottom, insets.trailing], placement)
    }
    public func contentMargins(_ edges: Edge.Set = .all, _ length: Double?, for placement: ContentMarginPlacement = .automatic) -> some View {
        margins(edges, [length, length, length, length], placement)
    }
    public func contentMargins(_ length: Double, for placement: ContentMarginPlacement = .automatic) -> some View {
        contentMargins(.all, length, for: placement)
    }
    private func margins(_ edges: Edge.Set, _ lengths: [Double?], _ placement: ContentMarginPlacement) -> Group {
        guard placement != .scrollIndicators else { return group }
        return modify { node in
            node.changeMargins { margins in
                for (index, edge) in [Edge.top, .leading, .bottom, .trailing].enumerated() where edges.contains(edge) {
                    margins[index] = margins[index] ?? lengths[index]
                }
            }
        }
    }

    public func listRowInsets(_ insets: EdgeInsets?) -> some View {
        rows { row in
            guard let insets, row.insets.allSatisfy({ $0 == nil }) else { return }
            row.insets = [insets.top, insets.leading, insets.bottom, insets.trailing]
        }
    }
    public func listRowInsets(_ edges: Edge.Set = .all, _ length: CGFloat?) -> some View {
        let length = length.map { Double($0) }
        return rows { row in
            for (index, edge) in [Edge.top, .leading, .bottom, .trailing].enumerated() where edges.contains(edge) {
                row.insets[index] = row.insets[index] ?? length
            }
        }
    }

    public func listRowSeparator(_ visibility: Visibility, edges: VerticalEdge.Set = .all) -> some View {
        rows { row in edges.forEach { row.separators[$0] = row.separators[$0] ?? visibility } }
    }
    public func listRowSeparatorTint(_ color: Color?, edges: VerticalEdge.Set = .all) -> some View {
        rows { row in edges.forEach { row.separatorTints[$0] = row.separatorTints[$0] ?? color } }
    }
    public func listSectionSeparator(_ visibility: Visibility, edges: VerticalEdge.Set = .all) -> some View {
        rows { row in edges.forEach { row.sectionLines[$0] = row.sectionLines[$0] ?? visibility } }
    }
    public func listRowBackground(_ view: (some View)?) -> some View {
        guard let view else { return group }
        return ViewBuilder.pair(group, view.group) { nodes, back in
            Group(nodes).rows { $0.background = $0.background ?? back }.finished
        }
    }
    public func listSectionSpacing(_ spacing: ListSectionSpacing) -> some View {
        modify { node in
            if node.isSection { node.changeRow { $0.spacing = $0.spacing ?? spacing.points } }
            else { node.changeLists { $0.sectionSpacing = $0.sectionSpacing ?? spacing.points } }
        }
    }
    public func listSectionSpacing(_ spacing: Double) -> some View { listSectionSpacing(.custom(spacing)) }
    public func headerProminence(_ prominence: Prominence) -> some View {
        modify { node in
            node.children = node.children?.map {
                var child = $0
                if child.rowTraits?.part == .header { child.changeRow { $0.isProminent = prominence == .increased } }
                return child
            }
        }
    }

    public func deleteDisabled(_ isDisabled: Bool) -> some View { rows { $0.keeps = $0.keeps || isDisabled } }
    public func moveDisabled(_ isDisabled: Bool) -> some View { rows { $0.staysPut = $0.staysPut || isDisabled } }

    /// `["swipe", row, "left"]` shows the actions on the trailing side, and `"right"` those on the leading side.
    public func swipeActions(
        edge: HorizontalEdge = .trailing, allowsFullSwipe: Bool = true, @ViewBuilder content: () -> Group
    ) -> some View {
        let (group, actions) = (group, content())
        return Group { tree in
            let place = tree.path
            let nodes = tree.render(group, at: .position(0))
            let buttons = tree.render(actions, at: .position(1))
            return nodes.enumerated().map { index, node in
                var node = node
                node.changeRow {
                    if $0.place.isEmpty { $0.place = place + [.position(index)] }
                    $0.actions[edge, default: []] += buttons
                }
                return node
            }
        }
    }

    public func padding(_ insets: EdgeInsets) -> some View {
        modify { $0.order(.padding([insets.top, insets.leading, insets.bottom, insets.trailing])) }
    }
}

extension Group {
    /// The nodes of a group that needs no tree.
    var finished: [Node] { if case .ready(let nodes) = content { nodes } else { [] } }
}

private extension VerticalEdge.Set {
    func forEach(_ body: (VerticalEdge) -> Void) {
        if contains(.top) { body(.top) }
        if contains(.bottom) { body(.bottom) }
    }
}

extension ForEach {
    func editing(_ change: (RowEdits) -> Void) -> ForEach {
        var copy = self
        let edits = RowEdits(edits as? RowEdits)
        change(edits)
        copy.edits = edits
        return copy
    }
}

private extension ListTraits {
    var json: String {
        var text = ",\"listStyle\":\"\(style ?? "insetGrouped")\""
        if isForm { text += ",\"form\":true" }
        if hidesBackground { text += ",\"bare\":true" }
        if let rowSpacing { text += ",\"rowSpacing\":\(rowSpacing)" }
        if let sectionSpacing { text += ",\"sectionSpacing\":\(sectionSpacing)" }
        if let minRow { text += ",\"minRow\":\(minRow)" }
        if let minHeader { text += ",\"minHeader\":\(minHeader)" }
        text += MarginNote(margins).json()
        return text
    }
}

private extension RowTraits {
    func json() throws -> String {
        var parts: [String] = []
        if let part { parts.append("\"part\":\"\(part.rawValue)\"") }
        if isProminent { parts.append("\"prominent\":true") }
        if insets.contains(where: { $0 != nil }) {
            parts.append("\"insets\":[\(insets.map { $0.map { "\($0)" } ?? "null" }.joined(separator: ","))]")
        }
        for (edge, name) in [(VerticalEdge.top, "top"), (.bottom, "bottom")] {
            if let visibility = separators[edge], visibility != .automatic { parts.append("\"\(name)\":\(visibility == .visible)") }
            if let visibility = sectionLines[edge], visibility != .automatic {
                parts.append("\"section\(edge == .top ? "Top" : "Bottom")\":\(visibility == .visible)")
            }
            if let color = separatorTints[edge] { parts.append("\"\(name)Tint\":\"\(color.rawValue)\"") }
        }
        if let spacing { parts.append("\"spacing\":\(spacing)") }
        if let mark { parts.append("\"mark\":\"\(mark)\"") }
        if hasHandle { parts.append("\"handle\":true") }
        if isPicked { parts.append("\"picked\":true") }
        if let edge = opened { parts.append("\"opened\":\"\(edge == .leading ? "leading" : "trailing")\"") }
        if edits?.rows.move != nil, !staysPut { parts.append("\"moves\":true") }
        if let background {
            var nodes = ""
            try nodes.appendOrdered(background)
            parts.append("\"background\":" + nodes)
        }
        return parts.isEmpty ? "" : ",\"row\":{" + parts.joined(separator: ",") + "}"
    }
}
