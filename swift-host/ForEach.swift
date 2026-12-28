// A file of its own, so that apps without a ForEach don't link it.

public struct ForEach: View, Primitive {
    @_spi(Resources) public private(set) var rows: [(AnyHashable, Group)]
    private(set) var tagsAreOffsets = false
    /// Some elements have the ID of one before them. As on iOS, that one shows in their place.
    private var repeats = false
    var edits: RowMarking?

    public var body: Group {
        return Group { tree in
            if repeats { return repeated(in: tree) }
            guard tree.windows, !tree.namesRows, tree.tabs == nil, let window = tree.windowing?.rows(at: tree.path) else {
                return rows.enumerated().flatMap { row($0, $1, in: tree) }
            }
            let ids = rows.map(\.0)
            #if VPHONE_HOT
            if tree.isRedrawing { window.wantKnown() }
            #endif
            let shown = window.shown(of: ids)
            tree.skips(window)
            var (nodes, start): ([Node], Int) = ([], 0)
            for (offset, item) in rows.enumerated() where shown?.contains(item.0) != false {
                if start < offset { nodes.append(window.skip(ids[start..<offset])) }
                start = offset + 1
                nodes += row(offset, item, in: tree).map {
                    var node = $0
                    node.cell = Cell(item.0, of: window, in: node.cell)
                    return node
                }
            }
            if start < ids.count { nodes.append(window.skip(ids[start...])) }
            return nodes
        }
    }

    /// A lazy stack leaves the repeated rows out, and a list or other stack shows the first one again.
    private func repeated(in tree: ViewTree) -> [Node] {
        var known: [AnyHashable: [Node]] = [:]
        if tree.windows, tree.windowing?.isLazyStack == true {
            var copy = self
            (copy.repeats, copy.rows) = (false, rows.filter { known.updateValue([], forKey: $0.0) == nil })
            return tree.render(copy.body)
        }
        return rows.enumerated().flatMap { offset, item in
            let nodes = known[item.0] ?? tree.render(item.1, at: .item(item.0))
            known[item.0] = nodes
            return finish(nodes, offset, item.0, in: tree)
        }
    }

    private func row(_ offset: Int, _ item: (AnyHashable, Group), in tree: ViewTree) -> [Node] {
        finish(tree.render(item.1, at: .item(item.0)), offset, item.0, in: tree)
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

    public init(_ data: Range<Int>, @ViewBuilder content: (Int) -> Group) {
        self.init(data, id: \.self, content: content)
        tagsAreOffsets = true
    }

    public init<Data: RandomAccessCollection>(
        _ data: Data, @ViewBuilder content: (Data.Element) -> Group
    ) where Data.Element: Identifiable {
        self.init(data, id: \.id, content: content)
    }

    /// A closure with a `return` is no `ViewBuilder`, so it gives the view itself.
    @_disfavoredOverload public init(_ data: Range<Int>, content: (Int) -> some View) { self.init(data) { content($0).group } }
    @_disfavoredOverload public init<Data: RandomAccessCollection>(
        _ data: Data, content: (Data.Element) -> some View
    ) where Data.Element: Identifiable { self.init(data, id: \.id) { content($0).group } }
    @_disfavoredOverload public init<Data: RandomAccessCollection, ID: Hashable>(
        _ data: Data, id: KeyPath<Data.Element, ID>, content: (Data.Element) -> some View
    ) { self.init(data, id: id) { content($0).group } }

    public init<Data: RandomAccessCollection, ID: Hashable>(
        _ data: Data, id: KeyPath<Data.Element, ID>, @ViewBuilder content: (Data.Element) -> Group
    ) {
        var seen: Set<ID> = []
        var rows: [(AnyHashable, Group)] = []
        for element in data {
            let key = element[keyPath: id]
            guard key == key else {
                Host.unsupported = "ForEach has an ID that is not equal to itself. Use stable, unique IDs."
                self.rows = []
                return
            }
            if seen.insert(key).inserted {
                rows.append((AnyHashable(key), content(element)))
            } else {
                repeats = true
                rows.append(rows.first { $0.0 == AnyHashable(key) }!)
            }
        }
        self.rows = rows
    }
}
