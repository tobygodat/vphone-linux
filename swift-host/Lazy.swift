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

    private let node: Node, note: LazyNote, isRow: Bool
    /// `length` and `edges` are what a skipped row takes up, and what it shows to the views before and after it.
    private typealias Item = (content: Spot.Content, view: Sized?, isWide: Bool, length: Double, edges: (EdgeKind?, EdgeKind?), outer: Cell?)
    private let items: [Item]
    private var known: [Double?: (lines: [Line], length: Double, width: Double)] = [:]

    init(_ node: Node, _ note: LazyNote, _ face: Typeface, in measurer: Measurer) {
        (self.node, self.note, isRow) = (node, note, node.kind == "row")
        var items: [Item] = []
        func skip(_ id: AnyHashable, _ rows: Rows, in outer: Cell?) {
            let extent = rows.extent(of: id), length = rows.length(of: id)
            let cells = note.tracks == nil || extent?.cells.isEmpty != false ? [length] : extent!.cells
            items += cells.map { (.skipped(rows, id), nil, false, $0, (extent?.first, extent?.last), outer) }
        }
        func add(_ nodes: [Node], isSection: Bool) {
            for child in nodes {
                if child.isSection { add(child.children ?? [], isSection: true) }
                else if let run = child.list as? SkipNote, let rows = run.rows { for id in run.ids { skip(id, rows, in: child.cell) } }
                else {
                    let view = measurer.view(child, face, isRow: node.kind == "row")
                    items.append((.node(child), view, isSection && child.rowTraits?.part != nil, 0, (view.ends.0, view.ends.1), nil))
                }
            }
        }
        add(node.children ?? [], isSection: false)
        self.items = items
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
                    if let view = item.view { line.views.append((view, track.start, track.width, part)) }
                }
            } else if let view = items[index].view { line.views = [(view, 0, room, aside)] }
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
        let spots = lines.flatMap { line in
            var views = line.views[...]
            return items[line.spots].map { item in
                // By itself, because the rest of its line can be as long as other rows are expected to be.
                let own = item.view.flatMap { _ in views.popFirst() }.map { size($0.view, nil, $0.width).along } ?? item.length
                return Spot(content: item.content, start: line.start, end: line.start + line.length, own: note.tracks == nil ? nil : own,
                            edges: (item.edges.0 ?? .box, item.edges.1 ?? .box), outer: item.outer)
            }
        }
        let holding = Holding(key: ObjectIdentifier(note.key), spots: spots, start: from - more, end: from + (isRow ? clip.width : clip.height) + more,
                              scroll: scene.scrolls.last { $0.isPlacing && $0.isVertical != isRow }, top: from, isList: false)
        scene.holdings.append(holding)
        let shift = note.tracks == nil ? 0 : ((isRow ? own.height : own.width) - wide) * aside
        for line in lines where !line.spots.isEmpty {
            for index in line.spots {
                guard let id = scene.sought, scene.target == nil, spots[index].has(id), let scroll = scene.scrolls.last(where: { $0.isPlacing }) else { continue }
                let box = isRow ? Box(x: x + line.start, y: y, width: line.length, height: own.height) : Box(x: x, y: y + line.start, width: own.width, height: line.length)
                scene.target = (scroll, box, items[index].view != nil)
            }
            guard holding.shows(spots[line.spots.lowerBound]) else { continue }
            for (view, track, width, part) in line.views {
                let size = size(view, nil, width)
                let isWide = note.tracks != nil && line.spots.count == 1 && items[line.spots.lowerBound].isWide
                let room = note.tracks == nil || isWide ? (isRow ? own.height : own.width) : width ?? size.across
                let across = (isWide ? 0 : shift) + track + (room - size.across) * part
                if isRow { view.put(x + line.start, y + across, nil, width, in: scene) } else { view.put(x + across, y + line.start, width, nil, in: scene) }
            }
        }
    }
}
