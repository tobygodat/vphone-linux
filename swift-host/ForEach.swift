// A file of its own, so that apps without a ForEach don't link it.

public struct ForEach: View, Primitive {
    @_spi(Resources) public var rows: [(AnyHashable, Group)] { zip(ids, views.at(shown ?? Array(ids.indices))).map { ($0, $1) } }
    private let ids: [AnyHashable], views: RowViews
    private(set) var tagsAreOffsets = false
    /// Set if some elements have the ID of one before them. As on iOS, that one shows in their place.
    private var shown: [Int]?
    var edits: RowMarking?

    public var body: Group {
        return Group { tree in
            if let shown { return repeated(shown, in: tree) }
            guard tree.windows, !tree.namesRows, tree.tabs == nil, let window = tree.windowing?.rows(at: tree.path) else {
                return zip(ids.indices, views.at(ids.indices)).flatMap { row($0, $1, in: tree) }
            }
            #if VPHONE_HOT
            if tree.isRedrawing { window.wantKnown() }
            #endif
            let inView = window.shown(of: ids)
            tree.skips(window)
            var (nodes, start): ([Node], Int) = ([], 0)
            let offsets = ids.indices.filter { inView?.contains(ids[$0]) != false }
            for (offset, view) in zip(offsets, views.at(offsets)) {
                if start < offset { nodes.append(window.skip(ids[start..<offset])) }
                start = offset + 1
                nodes += row(offset, view, in: tree).map {
                    var node = $0
                    node.cell = Cell(ids[offset], of: window, in: node.cell)
                    return node
                }
            }
            if start < ids.count { nodes.append(window.skip(ids[start...])) }
            return nodes
        }
    }

    /// A lazy stack leaves the repeated rows out, and a list or other stack shows the first one again.
    private func repeated(_ shown: [Int], in tree: ViewTree) -> [Node] {
        if tree.windows, tree.windowing?.isLazyStack == true {
            let own = ids.indices.filter { shown[$0] == $0 }
            var copy = ForEach(ids: own.map { ids[$0] }, views: RowViews(count: own.count) { [views] in views.at([own[$0]])[0] })
            (copy.tagsAreOffsets, copy.edits) = (tagsAreOffsets, edits)
            return tree.render(copy.body)
        }
        var known: [Int: [Node]] = [:]
        return zip(ids.indices, views.at(shown)).flatMap { offset, view in
            let nodes = known[shown[offset]] ?? tree.render(view, at: .item(ids[offset]))
            known[shown[offset]] = nodes
            return finish(nodes, offset, ids[offset], in: tree)
        }
    }

    private func row(_ offset: Int, _ view: Group, in tree: ViewTree) -> [Node] {
        finish(tree.render(view, at: .item(ids[offset])), offset, ids[offset], in: tree)
    }

    private func finish(_ nodes: [Node], _ offset: Int, _ id: AnyHashable, in tree: ViewTree) -> [Node] {
        var nodes = nodes
        nodes = edits?.mark(nodes, offset, at: tree.path + [.item(id)]) ?? nodes
        if tree.namesCells { for index in nodes.indices { nodes[index].cell = Cell(id, of: nil, in: nodes[index].cell) } }
        if tree.namesRows {
            if nodes.count != 1 { Host.unsupported = "Picker needs one Text or Label per ForEach option." }
            let tag = tagsAreOffsets ? AnyHashable(offset) : id
            for i in nodes.indices { nodes[i].tag = nodes[i].tag ?? tag }
        }
        return nodes
    }

    public init(_ data: Range<Int>, @ViewBuilder content: @escaping (Int) -> Group) {
        self.init(data, id: \.self, content: content)
        tagsAreOffsets = true
    }

    public init<Data: RandomAccessCollection>(
        _ data: Data, @ViewBuilder content: @escaping (Data.Element) -> Group
    ) where Data.Element: Identifiable {
        self.init(data, id: \.id, content: content)
    }

    /// A closure with a `return` is no `ViewBuilder`, so it gives the view itself.
    @_disfavoredOverload public init(_ data: Range<Int>, content: @escaping (Int) -> some View) { self.init(data) { content($0).group } }
    @_disfavoredOverload public init<Data: RandomAccessCollection>(
        _ data: Data, content: @escaping (Data.Element) -> some View
    ) where Data.Element: Identifiable { self.init(data, id: \.id) { content($0).group } }
    @_disfavoredOverload public init<Data: RandomAccessCollection, ID: Hashable>(
        _ data: Data, id: KeyPath<Data.Element, ID>, content: @escaping (Data.Element) -> some View
    ) { self.init(data, id: id) { content($0).group } }

    public init<Data: RandomAccessCollection, ID: Hashable>(
        _ data: Data, id: KeyPath<Data.Element, ID>, @ViewBuilder content: @escaping (Data.Element) -> Group
    ) {
        let elements = Array(data)
        var first: [ID: Int] = [:], ids: [AnyHashable] = [], shown: [Int] = []
        for (offset, element) in elements.enumerated() {
            let key = element[keyPath: id]
            guard key == key else {
                Host.unsupported = "ForEach has an ID that is not equal to itself. Use stable, unique IDs."
                self.init(ids: [], views: RowViews(count: 0) { _ in Group([]) })
                return
            }
            let known = first[key]
            if known == nil { first[key] = offset }
            ids.append(AnyHashable(key))
            shown.append(known ?? offset)
        }
        self.init(ids: ids, views: RowViews(count: elements.count) { content(elements[$0]) })
        if first.count < ids.count { self.shown = shown }
    }

    private init(ids: [AnyHashable], views: RowViews) { (self.ids, self.views) = (ids, views) }
}

/// Makes the view of a row when it is first shown, so that a long list costs only the rows in view. A row counts as part of
/// the body around it: what it reads runs that body again, and until then its view stays the same.
@MainActor private final class RowViews {
    private let count: Int, make: (Int) -> Group
    private var made: [Group?] = [], body: Reader?

    init(count: Int, _ make: @escaping (Int) -> Group) { (self.count, self.make) = (count, make) }

    func at(_ offsets: some Collection<Int>) -> [Group] {
        guard let record = Reading.record, count > 0 else { return offsets.map(make) }
        let now = record.reader(for: .body)
        if body !== now { (body, made) = (now, Array(repeating: nil, count: count)) }
        if offsets.contains(where: { made[$0] == nil }) {
            let part = Reading.part
            Reading.part = .body
            defer { Reading.part = part }
            func fill() { for offset in offsets where made[offset] == nil { made[offset] = make(offset) } }
            if part == .body { fill() } else { Reading.track(fill) }
        }
        return offsets.map { made[$0]! }
    }
}
