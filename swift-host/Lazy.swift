import CoreFoundation

/// A lazy stack or grid: how it places its views.
final class LazyNote: Note, RowMeasuring {
    let tracks: [GridItem]?
    let key: ScrollSpot
    init(_ tracks: [GridItem]?, key: ScrollSpot) { (self.tracks, self.key) = (tracks, key) }
    @MainActor func box(_ node: Node, _ face: Typeface, in measurer: Measurer) -> Sized {
        LazyBox(node, self, face, in: measurer)
    }
    override func json() -> String {
        guard let tracks else { return ",\"lazy\":true" }
        return ",\"lazy\":true,\"tracks\":[" + tracks.map(\.json).joined(separator: ",") + "]"
    }
}

public struct GridItem: Sendable {
    public enum Size: Sendable {
        case fixed(CGFloat)
        case flexible(minimum: CGFloat = 10, maximum: CGFloat = .infinity)
        case adaptive(minimum: CGFloat, maximum: CGFloat = .infinity)
    }
    public var size: Size
    public var spacing: CGFloat?
    public var alignment: Alignment?
    public init(_ size: Size = .flexible(), spacing: CGFloat? = nil, alignment: Alignment? = nil) {
        (self.size, self.spacing, self.alignment) = (size, spacing, alignment)
    }

    fileprivate var parts: (kind: String, least: Double, most: Double) {
        switch size {
        case .fixed(let size): ("fixed", size, size)
        case .flexible(let least, let most): ("flexible", least, most)
        case .adaptive(let least, let most): ("adaptive", least, most)
        }
    }

    fileprivate var json: String {
        let (kind, least, most) = parts
        let place = alignment.map { "[\"\($0.horizontal.line.told)\",\"\($0.vertical.line.told)\"]" } ?? "null"
        return "[\"\(kind)\",\(Double(least)),\(most == .infinity ? "\"infinity\"" : "\(Double(most))"),\(Double(spacing ?? 8)),\(place)]"
    }

    /// The start, width and alignment of each track in the room, and the width of them all.
    fileprivate static func solve(_ items: [GridItem], _ room: Double) -> (tracks: [(start: Double, width: Double, alignment: Alignment?)], width: Double) {
        let gaps = items.map { Double($0.spacing ?? 8) }
        var left = room - gaps.dropLast().reduce(0, +)
        var waiting = 0.0
        for item in items { if case .fixed(let size) = item.size { left -= size } else { waiting += 1 } }
        var (tracks, at): ([(start: Double, width: Double, alignment: Alignment?)], Double) = ([], 0)
        for (item, gap) in zip(items, gaps) {
            let (kind, least, most) = item.parts
            var (width, count) = (least, 1)
            if kind != "fixed" {
                let share = max(0, left / waiting)
                if kind == "adaptive" { count = share == .infinity ? 1 : max(1, Int((share + gap) / (least + gap))) }
                width = max(least, min(most, (share - Double(count - 1) * gap) / Double(count)))
                left -= width * Double(count) + Double(count - 1) * gap
                waiting -= 1
            }
            for _ in 0..<count {
                tracks.append((at, width, item.alignment))
                at += width + gap
            }
        }
        return (tracks, max(0, at - (gaps.last ?? 0)))
    }
}

extension Node {
    /// Names this list or lazy stack while its rows are pruned.
    var holder: ObjectIdentifier? { isList ? spot.map(ObjectIdentifier.init) : (list as? LazyNote).map { ObjectIdentifier($0.key) } }
}

@MainActor private func lazy(_ kind: String, _ content: Group, _ tracks: [GridItem]? = nil, spacing: CGFloat?, _ change: @escaping (inout Node) -> Void) -> Group {
    Group { tree in
        let spot = tree.scrollSpot()
        let children = Windows.rows(in: tree, spot, isLazyStack: true) { tree.render(content) }
        var node = Node(kind: kind, children: children, gap: spacing.map { Double($0) } ?? 8, isSpaced: spacing != nil, ordered: true,
                        extras: NodeExtrasBox(NodeExtras(list: LazyNote(tracks, key: spot))))
        change(&node)
        return [node]
    }
}

public struct PinnedScrollableViews: OptionSet, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let sectionHeaders = Self(rawValue: 1)
    public static let sectionFooters = Self(rawValue: 2)
}

public struct LazyVStack: View, Primitive {
    public let body: Group
    public init(alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, pinnedViews: PinnedScrollableViews = .init(),
                @ViewBuilder content: () -> Group) {
        body = lazy("column", content(), spacing: spacing) { $0.alignment = alignment }
    }
}

public struct LazyHStack: View, Primitive {
    public let body: Group
    public init(alignment: VerticalAlignment = .center, spacing: CGFloat? = nil, pinnedViews: PinnedScrollableViews = .init(),
                @ViewBuilder content: () -> Group) {
        body = lazy("row", content(), spacing: spacing) { $0.rowAlignment = alignment }
    }
}

public struct LazyVGrid: View, Primitive {
    public let body: Group
    public init(columns: [GridItem], alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil,
                pinnedViews: PinnedScrollableViews = .init(), @ViewBuilder content: () -> Group) {
        body = lazy("column", content(), columns, spacing: spacing) { $0.alignment = alignment }
    }
}

public struct LazyHGrid: View, Primitive {
    public let body: Group
    public init(rows: [GridItem], alignment: VerticalAlignment = .center, spacing: CGFloat? = nil,
                pinnedViews: PinnedScrollableViews = .init(), @ViewBuilder content: () -> Group) {
        body = lazy("row", content(), rows, spacing: spacing) { $0.rowAlignment = alignment }
    }
}

public struct ScrollViewProxy {
    fileprivate let windows: Windows
    @preconcurrency @MainActor public func scrollTo(_ id: some Hashable, anchor: UnitPoint? = nil) { windows.scroll(to: AnyHashable(id), anchor: anchor) }
}

public struct ScrollViewReader: View, Primitive {
    public let body: Group
    public init(@ViewBuilder content: @escaping (ScrollViewProxy) -> Group) {
        body = Group { tree in
            tree.namesCells = true
            return tree.render(content(ScrollViewProxy(windows: Windows.of(tree))))
        }
    }
}

/// The places of the views of a lazy stack or grid, by the rules of lists.py.
final class LazyBox: Sized {
    private struct Line {
        /// The first and last spot, and the views with their track.
        var spots: Range<Int>
        var start = 0.0, length = 0.0
        var views: [(view: Sized, start: Double, width: Double?, alignment: Double)] = []
    }

    /// A view, or rows that are not built. Those that hold one cell each and are out of view are placed together.
    private enum Part {
        case view(Node, Sized)
        case skipped(Rows, outer: Cell?, isPlain: Bool)
    }
    /// One cell. Most of those of a long grid are not built, so this holds nothing that has to be counted.
    private struct Item {
        let part: Int
        /// Which row it is, or -1 for a view.
        var offset = -1
        var isWide = false
        /// What a skipped row takes up, and what it shows to the views before and after it.
        var length = 0.0
        var edges: (EdgeKind?, EdgeKind?)
    }

    private let node: Node, note: LazyNote, isRow: Bool
    private let parts: [Part], items: [Item]
    private var known: [Double?: (lines: [Line], length: Double, width: Double)] = [:]

    init(_ node: Node, _ note: LazyNote, _ face: Typeface, in measurer: Measurer) {
        (self.node, self.note, isRow) = (node, note, node.kind == "row")
        var (parts, items): ([Part], [Item]) = ([], [])
        func skip(_ run: SkipNote, of rows: Rows, in outer: Cell?) {
            var isPlain = outer == nil
            for offset in run.ids.indices {
                let extent = rows.extent(at: offset)
                var item = Item(part: parts.count, offset: offset, length: rows.length(at: offset), edges: (extent?.first, extent?.last))
                if note.tracks != nil, let cells = extent?.cells, !cells.isEmpty {
                    if cells.count > 1 { isPlain = false }
                    for cell in cells {
                        item.length = cell
                        items.append(item)
                    }
                } else { items.append(item) }
            }
            parts.append(.skipped(rows, outer: outer, isPlain: isPlain))
        }
        func add(_ nodes: [Node], isSection: Bool) {
            for child in nodes {
                if child.isSection { add(child.children ?? [], isSection: true) }
                else if let run = child.list as? SkipNote, let rows = run.rows { skip(run, of: rows, in: child.cell) }
                else {
                    let view = measurer.view(child, face, isRow: node.kind == "row")
                    items.append(Item(part: parts.count, isWide: isSection && child.rowTraits?.part != nil, edges: (view.ends.0, view.ends.1)))
                    parts.append(.view(child, view))
                }
            }
        }
        add(node.children ?? [], isSection: false)
        (self.parts, self.items) = (parts, items)
    }

    private func view(_ item: Item) -> Sized? {
        // Taking the part of each skipped cell apart would cost more than everything else.
        if item.offset < 0, case .view(_, let view) = parts[item.part] { view } else { nil }
    }

    private func size(_ view: Sized, _ along: Double?, _ across: Double?) -> (along: Double, across: Double) {
        let size = isRow ? view.size(along, across) : view.size(across, along)
        return isRow ? (size.width, size.height) : (size.height, size.width)
    }

    private func layout(_ room: Double?) -> (lines: [Line], length: Double, width: Double) {
        if let known = known[room] { return known }
        let tracks = note.tracks.map { GridItem.solve($0, room ?? 10) }
        var (lines, at): ([Line], Double) = ([], 0)
        var (index, before): (Int, EdgeKind?) = (0, nil)
        while index < items.count {
            var line = Line(spots: index..<index + 1)
            if let tracks, !items[index].isWide {
                while line.spots.upperBound < items.count, line.spots.count < tracks.tracks.count, !items[line.spots.upperBound].isWide {
                    line.spots = index..<line.spots.upperBound + 1
                }
                for (item, track) in zip(items[line.spots], tracks.tracks) {
                    let part = track.alignment.map { isRow ? $0.part.1 : $0.part.0 } ?? aside
                    if let view = view(item) { line.views.append((view, track.start, track.width, part)) }
                }
            } else if let view = view(items[index]) { line.views = [(view, 0, room, aside)] }
            let first = items[index]
            if index > 0 {
                at += note.tracks != nil || node.isSpaced ? node.gap ?? 8
                    : isRow ? 8 : EdgeKind.gap(before ?? first.edges.0 ?? .box, first.edges.0 ?? before ?? .box)
            }
            line.start = at
            for (view, _, width, _) in line.views { line.length = max(line.length, size(view, nil, width).along) }
            for item in items[line.spots] { line.length = max(line.length, item.length) }
            at += line.length
            before = first.edges.1
            lines.append(line)
            index = line.spots.upperBound
        }
        let widest = lines.flatMap(\.views).map { size($0.view, nil, $0.width).across }.max() ?? 0
        let result = (lines, at, tracks?.width ?? widest)
        known[room] = result
        return result
    }

    private var aside: Double {
        isRow ? Alignment(horizontal: .center, vertical: node.rowAlignment ?? .center).part.1 : Alignment(horizontal: node.alignment ?? .center, vertical: .center).part.0
    }

    override func measure(_ width: Double?, _ height: Double?) -> Size {
        let room = isRow ? height : width
        let (_, length, wide) = layout(room)
        return isRow ? Size(width: length, height: room ?? wide) : Size(width: room ?? wide, height: length)
    }

    override func place(_ x: Double, _ y: Double, _ width: Double?, _ height: Double?, in scene: Scenery) {
        let room = isRow ? height : width
        let own = size(width, height)
        let (lines, _, wide) = layout(room)
        let (clip, start, more) = (scene.clip, isRow ? x : y, isRow ? scene.length.width : scene.length.height)
        let from = (isRow ? clip.x : clip.y) - start
        let first = from - more, end = from + (isRow ? clip.width : clip.height) + more
        let holding = Holding(key: ObjectIdentifier(note.key), spots: spots(lines, in: (first, end), isExact: scene.tells), start: first, end: end,
                              scroll: scene.scrolls.last { $0.isPlacing && $0.isVertical != isRow }, top: from, isList: false)
        scene.holdings.append(holding)
        let shift = note.tracks == nil ? 0 : ((isRow ? own.height : own.width) - wide) * aside
        if let id = scene.sought, scene.target == nil, let scroll = scene.seeker {
            for line in lines where scene.target == nil {
                guard let item = items[line.spots].first(where: { has(id, $0) }) else { continue }
                let box = isRow ? Box(x: x + line.start, y: y, width: line.length, height: own.height) : Box(x: x, y: y + line.start, width: own.width, height: line.length)
                scene.target = (scroll, box, view(item) != nil)
            }
        }
        for line in lines where !line.views.isEmpty && Holding.shows(line.start, line.start + line.length, in: (first, end)) {
            for (view, track, width, part) in line.views {
                let size = size(view, nil, width)
                let isWide = note.tracks != nil && line.spots.count == 1 && items[line.spots.lowerBound].isWide
                let room = note.tracks == nil || isWide ? (isRow ? own.height : own.width) : width ?? size.across
                let across = (isWide ? 0 : shift) + track + (room - size.across) * part
                if isRow { view.put(x + line.start, y + across, nil, width, in: scene) } else { view.put(x + across, y + line.start, width, nil, in: scene) }
            }
        }
    }

    private func has(_ id: AnyHashable, _ item: Item) -> Bool {
        switch parts[item.part] {
        case .view(let node, _): node.cell.has(id)
        case .skipped(let rows, _, _): rows.ids[item.offset] == id
        }
    }

    /// The cells with their places. Skipped ones out of view that follow each other are one spot, unless each has to be exact.
    private func spots(_ lines: [Line], in window: (start: Double, end: Double), isExact: Bool) -> [Spot] {
        var spots: [Spot] = []
        let starts = lines.flatMap { line in repeatElement(line.start, count: line.spots.count) }
        var open: (rows: Rows, items: Range<Int>, end: Double)?
        func close() {
            guard let run = open else { return }
            let first = items[run.items.lowerBound], last = items[run.items.upperBound - 1]
            spots.append(Spot(content: .run(RowRun(run.rows, first.offset..<last.offset + 1, starts: starts[run.items])), start: starts[run.items.lowerBound],
                              end: run.end, edges: (first.edges.0 ?? .box, last.edges.1 ?? .box)))
            open = nil
        }
        for line in lines {
            var views = line.views[...]
            let lineEnd = line.start + line.length, isShown = Holding.shows(line.start, lineEnd, in: window)
            for index in line.spots {
                let item = items[index], edges = (item.edges.0 ?? .box, item.edges.1 ?? .box)
                switch parts[item.part] {
                case .view(let node, _):
                    close()
                    // By itself, because the rest of its line can be as long as other rows are expected to be.
                    let own = note.tracks == nil ? nil : views.popFirst().map { size($0.view, nil, $0.width).along }
                    spots.append(Spot(content: .node(node), start: line.start, end: lineEnd, own: own, edges: edges))
                case .skipped(let rows, _, isPlain: true) where !isShown && !isExact:
                    if let run = open, run.rows === rows, items[run.items.upperBound - 1].part == item.part {
                        open = (rows, run.items.lowerBound..<index + 1, lineEnd)
                    } else {
                        close()
                        open = (rows, index..<index + 1, lineEnd)
                    }
                case .skipped(let rows, let outer, _):
                    close()
                    spots.append(Spot(content: .skipped(rows, item.offset), start: line.start, end: lineEnd,
                                      own: note.tracks == nil ? nil : item.length, edges: edges, outer: outer))
                }
            }
        }
        close()
        return spots
    }
}
