/// Rows whose cells line up in columns. cells.py draws it, and `GridBox` has the same rules for apps that need places while they run.
public struct Grid: View, Primitive {
    public let body: Group

    public init(
        alignment: Alignment = .center, horizontalSpacing: Double? = nil, verticalSpacing: Double? = nil, @ViewBuilder content: () -> Group
    ) {
        body = content().map { rows in
            // What a modifier does to a row, it does to each of its cells.
            let rows = rows.map { row in
                guard row.list is GridRowNote else { return row }
                var row = row
                row.children = row.children?.map { cell in
                    var cell = cell
                    cell.steps += row.steps
                    return cell
                }
                row.steps = []
                return row
            }
            var node = Node(kind: "column", children: rows, ordered: true)
            node.list = GridNote(alignment, horizontalSpacing, verticalSpacing)
            return [node]
        }
    }
}

public struct GridRow: View, Primitive {
    public let body: Group
    public init(alignment: VerticalAlignment? = nil, @ViewBuilder content: () -> Group) {
        body = content().map { cells in
            var node = Node(kind: "row", children: cells, rowAlignment: alignment, ordered: true)
            node.list = GridRowNote()
            return [node]
        }
    }
}

extension View {
    /// How many columns the cell takes.
    public func gridCellColumns(_ count: Int) -> some View {
        modify {
            guard (1...1000).contains(count) else {
                Host.unsupported = "Use a number of columns from 1 to 1000."
                return
            }
            $0.setText("cellSpan", "\(count)")
        }
    }
    /// Where the cell stands in the room of its row and columns.
    public func gridCellAnchor(_ anchor: UnitPoint) -> some View { modify { $0.setText("cellAnchor", "[\(anchor.x),\(anchor.y)]") } }
    public func gridColumnAlignment(_ guide: HorizontalAlignment) -> some View {
        modify { $0.setText("cellColumn", "\(Alignment(horizontal: guide, vertical: .center).part.0)") }
    }
    /// The cell takes the size of its row or columns and asks for none.
    public func gridCellUnsizedAxes(_ axes: Axis.Set) -> some View {
        modify { $0.setText("cellUnsized", "[\(axes.contains(.horizontal)),\(axes.contains(.vertical))]") }
    }
}

private final class GridRowNote: Note {
    override func json() -> String { ",\"gridRow\":true" }
}

private final class GridNote: Note, RowMeasuring {
    let alignment: Alignment, across: Double?, down: Double?
    init(_ alignment: Alignment, _ across: Double?, _ down: Double?) { (self.alignment, self.across, self.down) = (alignment, across, down) }

    override func json() -> String {
        func gap(_ value: Double?) -> String { value.map { "\($0)" } ?? "null" }
        return ",\"grid\":[\"\(alignment.horizontal.line.told)\",\"\(alignment.vertical.line.told)\",\(gap(across)),\(gap(down))]"
    }

    func box(_ node: Node, _ face: Typeface, in measurer: Measurer) -> Sized {
        GridBox((node.children ?? []).map { child in
            guard child.list is GridRowNote else {
                return GridBox.Row(cells: [GridBox.Cell(child, measurer.view(child, face, isRow: false))], isWide: true, alignment: nil)
            }
            var inner = face
            inner.take(child)
            let cells = (child.children ?? []).map { GridBox.Cell($0, measurer.view($0, inner, isRow: true)) }
            return GridBox.Row(cells: cells, isWide: false, alignment: child.rowAlignment)
        }, alignment, across ?? 8, down)
    }
}

private final class GridBox: Sized {
    struct Cell {
        let view: Sized
        var span = 1, column: Double?, anchor: [Double]?, isUnsized = (across: false, down: false)
        init(_ node: Node, _ view: Sized) {
            self.view = view
            func list(_ text: String) -> [Substring] { text.dropFirst().dropLast().split(separator: ",") }
            for setting in node.text {
                switch setting.key {
                case "cellSpan": span = Int(setting.value) ?? 1
                case "cellColumn": column = Double(setting.value)
                case "cellAnchor": anchor = list(setting.value).compactMap { Double($0) }
                case "cellUnsized": isUnsized = (list(setting.value)[0] == "true", list(setting.value)[1] == "true")
                default: break
                }
            }
        }
    }
    struct Row {
        var cells: [Cell]
        /// A view outside of a row takes all columns.
        let isWide: Bool
        let alignment: VerticalAlignment?
    }

    private let rows: [Row], alignment: Alignment, across: Double, gaps: [Double], count: Int, places: [Double]
    private var known: [[Double?]: (columns: [Double], heights: [Double], size: Size)] = [:]

    init(_ rows: [Row], _ alignment: Alignment, _ across: Double, _ down: Double?) {
        let count = max(1, rows.map { $0.isWide ? 1 : $0.cells.reduce(0) { $0 + $1.span } }.max() ?? 1)
        (self.alignment, self.across, self.count) = (alignment, across, count)
        self.rows = rows.map { row in
            var row = row
            if row.isWide { row.cells[0].span = count }
            return row
        }
        let edges = rows.map { EdgeKind.together($0.cells.map(\.view)) }
        gaps = zip(edges, edges.dropFirst()).map { down ?? EdgeKind.gap($0.1, $1.0) }
        var places = [Double](repeating: alignment.part.0, count: count)
        for row in rows where !row.isWide {
            var at = 0
            for cell in row.cells {
                if let column = cell.column { places[at] = column }
                at += cell.span
            }
        }
        self.places = places
        super.init()
        ends = (edges.first?.0 ?? .box, edges.last?.1 ?? .box)
    }

    /// Shares `room` between parts like a stack does: the least flexible choose first, and each may take an equal share of what is left.
    private func share(_ room: Double?, _ count: Int, _ ask: (Int, Double?) -> Double) -> [Double] {
        guard var left = room, left != .infinity else { return (0..<count).map { ask($0, room) } }
        let least = (0..<count).map { ask($0, 0) }, spread = (0..<count).map { ask($0, .infinity) - least[$0] }
        var result = least
        for (done, index) in (0..<count).sorted(by: { (spread[$0], $0) < (spread[$1], $1) }).enumerated() {
            result[index] = ask(index, max(0, left / Double(count - done)))
            left -= result[index]
        }
        return result
    }

    /// Each cell with the first of its columns.
    private func placed(_ row: Row) -> [(cell: Cell, at: Int)] {
        var at = 0
        return row.cells.map { cell in
            defer { at += cell.span }
            return (cell, at)
        }
    }

    private func columns(_ width: Double?) -> [Double] {
        let cells = rows.flatMap(placed)
        let room = width.map { max(0, $0 - Double(count - 1) * across) }
        let single = (0..<count).map { column in cells.filter { $0.at == column && $0.cell.span == 1 && !$0.cell.isUnsized.across }.map(\.cell.view) }
        var columns = share(room, count) { column, width in single[column].map { $0.size(width, nil).width }.max() ?? 0 }
        for (cell, at) in cells where cell.span > 1 && !cell.isUnsized.across {
            let own = at..<at + cell.span, have = columns[own].reduce(0, +), inner = Double(cell.span - 1) * across
            let more = cell.view.size(room.map { $0 - columns.reduce(0, +) + have + inner }, nil).width - have - inner
            if more > 0 { for column in own { columns[column] += more / Double(cell.span) } }
        }
        return columns
    }

    private func wide(_ cell: Cell, _ at: Int, _ columns: [Double]) -> Double {
        columns[at..<at + cell.span].reduce(0, +) + Double(cell.span - 1) * across
    }

    /// Whether the row aligns the first or last baselines, and the highest one.
    private func base(_ row: Row, _ columns: [Double], _ height: Double?) -> (last: Bool, top: Double)? {
        let alignment = row.alignment ?? alignment.vertical
        guard alignment == .firstTextBaseline || alignment == .lastTextBaseline else { return nil }
        let last = alignment == .lastTextBaseline
        return (last, placed(row).filter { !$0.cell.isUnsized.down }.map { base(of: $0.cell, wide($0.cell, $0.at, columns), height, last) }.max() ?? 0)
    }
    private func base(of cell: Cell, _ width: Double, _ height: Double?, _ last: Bool) -> Double {
        cell.view.baseline(width, height, last: last) ?? cell.view.size(width, height).height
    }

    private func height(_ row: Row, _ columns: [Double], _ height: Double?) -> Double {
        let base = base(row, columns, height)
        return placed(row).filter { !$0.cell.isUnsized.down }.map { cell, at in
            let wide = wide(cell, at, columns), own = cell.view.size(wide, height).height
            return base.map { $0.top - self.base(of: cell, wide, height, $0.last) + own } ?? own
        }.max() ?? 0
    }

    private func plan(_ width: Double?, _ height: Double?) -> (columns: [Double], heights: [Double], size: Size) {
        if let plan = known[[width, height]] { return plan }
        let columns = columns(width)
        let heights = share(height.map { max(0, $0 - gaps.reduce(0, +)) }, rows.count) { self.height(rows[$0], columns, $1) }
        let size = Size(width: columns.reduce(0, +) + Double(count - 1) * across, height: heights.reduce(0, +) + gaps.reduce(0, +))
        known[[width, height]] = (columns, heights, size)
        return (columns, heights, size)
    }

    override func measure(_ width: Double?, _ height: Double?) -> Size { plan(width, height).size }

    override func place(_ x: Double, _ y: Double, _ width: Double?, _ height: Double?, in scene: Scenery) {
        let plan = plan(width, height)
        var top = y
        for (index, row) in rows.enumerated() {
            let high = plan.heights[index], base = base(row, plan.columns, high)
            for (cell, at) in placed(row) {
                let wide = wide(cell, at, plan.columns), own = cell.view.size(wide, high)
                let across = cell.anchor?[0] ?? cell.column ?? (row.isWide ? alignment.part.0 : places[at])
                let down = cell.anchor?[1] ?? Alignment(horizontal: .center, vertical: row.alignment ?? alignment.vertical).part.1
                let left = x + plan.columns[..<at].reduce(0, +) + Double(at) * self.across + (wide - own.width) * across
                let lift = cell.anchor == nil && !cell.isUnsized.down ? base.map { $0.top - self.base(of: cell, wide, high, $0.last) } : nil
                cell.view.put(left, top + (lift ?? (high - own.height) * down), wide, high, in: scene)
            }
            top += high + (index < gaps.count ? gaps[index] : 0)
        }
    }
}
