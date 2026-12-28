/// The places of a list's rows, headers and footers, by the rules of lists.py.
final class ListBox: ScrollBox {
    private struct Style {
        var margin = 0.0, inset = 16.0, top = 0.0, gap = 0.0
        var hasCards = false, hasNotes = true

        init(_ name: String) {
            switch name {
            case "plain": hasNotes = false
            case "inset": break
            case "grouped": (top, gap, hasCards) = (35, 35, true)
            default: (margin, inset, top, gap, hasCards) = (16, 20, 35, 35, true)
            }
        }
    }

    private struct Part {
        var header: [Node] = [], rows: [(node: Node, depth: Int)] = [], footer: [Node] = []
        var spacing: Double?
    }

    nonisolated static let row = 52.0
    /// The least height of a row. The larger sizes for accessibility need more anyway.
    private var least: Double {
        guard let size = face.typeSize, !size.hasPrefix("accessibility") else { return Self.row }
        return Self.row + Font.TextStyle.body.scaled(size).pitch - Font.TextStyle.body.lines[3]
    }
    /// What the round sign of a row in edit mode takes from its text.
    static let markRoom = 38.0
    /// How much further in the views of a disclosure group start than its button.
    private static let indent = 20.0

    private let style: Style, traits: ListTraits, face: Typeface, measurer: Measurer
    private var parts: [Part] = []
    private var known: [Double: [(spot: Spot, view: Sized?, insets: [Double], width: Double)]] = [:]
    private var tails: [Double: Double] = [:]

    init(_ node: Node, _ face: Typeface, in measurer: Measurer) {
        traits = node.listTraits ?? ListTraits()
        style = Style(traits.style ?? "insetGrouped")
        usual = (style.margin, style.margin)
        (self.face, self.measurer) = (face, measurer)
        super.init(node.spot ?? ScrollSpot())
        var loose = Part()
        func endLoose() {
            if !loose.rows.isEmpty { parts.append(loose) }
            loose = Part()
        }
        for (child, depth) in Self.flat(node.children) {
            guard child.isSection else {
                loose.rows.append((child, depth))
                continue
            }
            endLoose()
            var part = Part()
            for (node, depth) in Self.flat(child.children) {
                switch node.rowTraits?.part {
                case .header: part.header.append(node)
                case .footer: part.footer.append(node)
                case nil: part.rows.append((node, depth))
                }
            }
            part.spacing = child.rowTraits?.spacing
            parts.append(part)
        }
        endLoose()
    }

    /// The button and the views of a disclosure group are rows of their own, with the number of groups each is inside.
    /// The button, or what stands for it out of view, comes first.
    private static func flat(_ nodes: [Node]?, _ depth: Int = 0) -> [(Node, Int)] {
        (nodes ?? []).flatMap { node -> [(Node, Int)] in
            guard node.isDisclosure, let inside = node.children else { return [(node, depth)] }
            return flat(Array(inside.prefix(1)), depth) + flat(Array(inside.dropFirst()), depth + 1)
        }
    }

    override func measure(_ width: Double?, _ height: Double?) -> Size {
        let width = width ?? 320
        if let height { return Size(width: width, height: height) }
        _ = spots(width)
        return Size(width: width, height: tails[width]!)
    }

    override var margins: [Double] { traits.margins.map { $0 ?? 0 } }
    /// The space beside the cards, where the app gives none. It depends on where the list is.
    private var usual: (Double, Double)
    private var sides: (Double, Double) { (traits.margins[1] ?? usual.0, traits.margins[3] ?? usual.1) }
    /// The cards stay 16 points off the edges of the screen, and 8 off those of the list.
    private func setSides() {
        guard style.margin > 0 else { return }
        let new = (max(8, style.margin - max(0, box.x)), max(8, style.margin - max(0, Scenery.screen.width - box.x - box.width)))
        guard new != usual else { return }
        (usual, known, tails) = (new, [:], [:])
    }

    override func content() -> Size { size(box.width, nil) }

    override func placeContent(_ x: Double, _ y: Double, in scene: Scenery) {
        setSides()
        let rows = spots(box.width)
        let clip = scene.clip, window = (start: clip.y - y, end: clip.y + clip.height - y)
        let placed = rows.flatMap { row in
            if case .run(let run) = row.spot.content { run.split(in: window, isExact: scene.tells) } else { [row.spot] }
        }
        let holding = Holding(key: ObjectIdentifier(spot), spots: placed, start: window.start, end: window.end, scroll: self, top: spot.y, isList: true)
        scene.holdings.append(holding)
        for (row, view, insets, width) in rows {
            if let id = scene.sought, scene.target == nil, row.has(id) {
                var (start, end) = (row.start, row.end)
                if case .run(let run) = row.content, let own = run.start(of: id) { (start, end) = (own, own + run.rows.length(at: run.rows.offset(of: id)!)) }
                scene.target = (self, Box(x: x, y: y + start, width: box.width, height: end - start), view != nil)
            }
            if let view, holding.shows(row) {
                let room = row.end - row.start - insets[0] - insets[2]
                let top = y + row.start + insets[0] + (room - view.size(width, nil).height) / 2
                view.put(x + sides.0 + insets[1], top, width, nil, in: scene)
                // `layout.py` draws the separators with these answers.
                if view.isGuided { for edge in 7...8 { _ = view.guide(Line(number: UInt16(edge)), true, width, nil) } }
            }
        }
    }

    private func spots(_ width: Double) -> [(spot: Spot, view: Sized?, insets: [Double], width: Double)] {
        if let spots = known[width] { return spots }
        var spots: [(spot: Spot, view: Sized?, insets: [Double], width: Double)] = []
        var y = style.hasCards ? 0 : traits.margins[0] ?? 0
        let room = max(0, width - sides.0 - sides.1)

        func add(_ node: Node, _ face: Typeface, _ usual: [Double], least: Double, depth: Int = 0) {
            if let run = node.list as? SkipNote, let rows = run.rows {
                var starts: [Double] = []
                let first = y
                for offset in run.ids.indices {
                    if offset > run.ids.startIndex { y += traits.rowSpacing ?? 0 }
                    let length = rows.length(at: offset)
                    if node.cell == nil { starts.append(y) } else {
                        spots.append((Spot(content: .skipped(rows, offset), start: y, end: y + length, outer: node.cell), nil, usual, 0))
                    }
                    y += length
                }
                if !starts.isEmpty { spots.append((Spot(content: .run(RowRun(rows, run.ids.indices, starts: starts[...])), start: first, end: y), nil, usual, 0)) }
                return
            }
            var insets = zip(node.rowTraits?.insets ?? [nil, nil, nil, nil], usual).map { $0 ?? $1 }
            if node.rowTraits?.mark != nil { insets[1] += Self.markRoom }
            insets[1] += Self.indent * Double(depth)
            var content = node
            if let edge = node.rowTraits?.opened, let children = node.children {
                content = edge == .leading ? children[children.count - 1] : children[0]
            }
            let view = measurer.view(content, face)
            let width = max(0, room - insets[1] - insets[3])
            let height = max(least, view.size(width, nil).height + insets[0] + insets[2])
            spots.append((Spot(content: .node(node), start: y, end: y + height), view, insets, width))
            y += height
        }

        var (gap, isFooted) = (0.0, false)
        for (index, part) in parts.enumerated() {
            let own = part.spacing ?? traits.sectionSpacing ?? style.gap
            if !style.hasCards {
                y += gap + (part.header.isEmpty ? 0 : 22)
            } else if index == 0 {
                y += traits.margins[0] ?? (part.header.isEmpty && !isBelowTitle ? style.top : 0)
            } else {
                y += (isFooted ? 0 : gap / 2) + (part.header.isEmpty ? own / 2 : 0)
            }
            for node in part.header {
                var face = face
                face.font = node.rowTraits?.isProminent == true ? .system(.title3, weight: .semibold) : .headline
                add(node, face, [10, style.inset, 10, style.inset], least: traits.minHeader ?? 0)
            }
            var inner = face
            inner.isInRow = true
            for (offset, (node, depth)) in part.rows.enumerated() {
                add(node, inner, [15, style.inset, 15, style.inset], least: traits.minRow ?? least, depth: depth)
                // A footer that looks like a row keeps its distance like one.
                if offset < part.rows.count - 1 || !style.hasNotes && !part.footer.isEmpty { y += traits.rowSpacing ?? 0 }
            }
            for node in part.footer {
                var face = face
                if style.hasNotes { face.font = .caption }
                add(node, face, style.hasNotes ? [7, style.inset, 25.0 / 3, style.inset] : [15, style.inset, 15, style.inset], least: traits.minHeader ?? (style.hasNotes ? 0 : traits.minRow ?? least))
            }
            isFooted = !part.footer.isEmpty
            gap = own
        }
        known[width] = spots
        tails[width] = y + (traits.margins[2] ?? (parts.isEmpty || !style.hasCards ? 0 : 20))
        return spots
    }
}
