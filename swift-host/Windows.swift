/// Decides which rows to build. A list builds those that touch it, and a lazy stack also those within one more length of its
/// scroll view on each side, as Apple's recordings show. Rows keep their place by the length they had, or by the average of
/// the rows seen so far.
@MainActor final class Rows: Source, RowShowing {
    fileprivate let average: Average
    private(set) var ids: [AnyHashable] = []
    private var extents: [AnyHashable: Extent] = [:]
    private var built: Set<AnyHashable> = []
    private var wanted: Set<AnyHashable> = []
    /// Where each row is in `ids`, and its extent there. Most rows of a long list are out of view, and looking each of them up
    /// by its ID in every layout would cost far more than the rows in view.
    private var offsets: [AnyHashable: Int] = [:]
    private var places: [Extent?] = []
    /// For rows that are sections, or that a stack holds inside a row.
    private var needsAll = false

    fileprivate init(_ average: Average) { self.average = average }

    func shown(of ids: [AnyHashable]) -> [Int]? {
        read()
        if ids != self.ids {
            self.ids = ids
            offsets = Dictionary(zip(ids, ids.indices), uniquingKeysWith: { first, _ in first })
            places = ids.map { extents[$0] }
        }
        if needsAll { return nil }
        built = wanted
        return wanted.compactMap { offsets[$0] }.sorted()
    }

    #if VPHONE_HOT
    private var showsKnown = false
    func wantKnown() {
        wanted.formUnion(extents.keys)
        showsKnown = true
    }
    #endif

    func skip(_ ids: ArraySlice<AnyHashable>) -> Node { Node(kind: "skip", extras: NodeExtrasBox(NodeExtras(list: SkipNote(self, ids)))) }

    func offset(of id: AnyHashable) -> Int? { offsets[id] }

    func isSkipped(_ id: AnyHashable) -> Bool {
        !needsAll && !built.contains(id) && offsets[id] != nil
    }

    /// Until it is seen, a list row counts as 52 points, as on Apple, and other rows as the average of those seen.
    func length(at offset: Int) -> Double { places[offset]?.length ?? (average.isList ? ListBox.row : average.value) }
    func extent(at offset: Int) -> Extent? { places[offset] }

    /// Takes the lengths of the rows on screen, and returns whether one is new. Rows that turned out to hold nothing stay
    /// built, since they may change.
    fileprivate func learn(_ found: [AnyHashable: Extent]) -> Bool {
        var isNew = false
        for (id, extent) in found where extents[id].map({ !$0.isNear(extent) }) ?? true {
            isNew = true
            average.change(extents[id]?.length ?? 0, to: extent.length, isNew: extents[id] == nil)
            extents[id] = extent
            if let offset = offsets[id] { places[offset] = extent }
        }
        return isNew
    }
    /// `isSlow` keeps what is built, so that rows can't come and go forever.
    fileprivate func want(_ shown: Set<AnyHashable>, besides found: [AnyHashable: Extent], isSlow: Bool) {
        let empty = built.filter { isSlow || found[$0] == nil }
        want(empty.isEmpty ? shown : shown.union(empty.filter { offsets[$0] != nil }))
    }

    private func want(_ ids: Set<AnyHashable>) {
        wanted = ids
        #if VPHONE_HOT
        defer { showsKnown = false }
        if showsKnown, ids.isSubset(of: built) { return }
        #endif
        // Rows that left the view go as well, so that the lengths of the others don't depend on what happens to be built.
        if !needsAll, ids != built { changed() }
    }

    fileprivate func wantAll() -> Bool {
        guard !needsAll else { return false }
        needsAll = true
        changed()
        return true
    }
}

/// What a row took up when it was last built, so that it takes up the same while it is not.
struct Extent {
    fileprivate(set) var length = 0.0
    /// The length of each of its cells in a grid.
    fileprivate(set) var cells: [Double] = []
    /// What it starts and ends with, which decides the space around it in a stack.
    fileprivate(set) var first = EdgeKind.box, last = EdgeKind.box

    fileprivate func isNear(_ other: Extent) -> Bool {
        abs(length - other.length) < 0.001 && cells.count == other.cells.count && zip(cells, other.cells).allSatisfy { abs($0 - $1) < 0.001 }
            && (first, last) == (other.first, other.last)
    }
}

/// The average length of the rows of one list or lazy stack.
@MainActor private final class Average {
    /// In 1/1024 points, so that the order of the rows does not matter.
    private var total = 0
    private(set) var count = 0
    fileprivate(set) var isList = false
    var value: Double { count == 0 ? 52 : Double(total) / 1024 / Double(count) }

    func change(_ before: Double, to length: Double, isNew: Bool) {
        total += Self.rounded(length) - Self.rounded(before)
        if isNew { count += 1 }
    }
    private static func rounded(_ length: Double) -> Int { Int((min(length, 1e12) * 1024).rounded()) }
}

/// Rows that are not built or out of view, one after another.
final class SkipNote: Note {
    let rows: Rows?
    let ids: ArraySlice<AnyHashable>
    /// Its place in the list or stack, once the screen is settled.
    fileprivate let start: Double
    fileprivate var end: Double
    fileprivate init(_ rows: Rows, _ ids: ArraySlice<AnyHashable>) { (self.rows, self.ids, start, end) = (rows, ids, 0, 0) }
    fileprivate init(from start: Double, to end: Double) { (rows, ids, self.start, self.end) = (nil, [], start, end) }
    override func json() -> String { ",\"length\":\(max(0, end - start))" }
}

/// One row, header, footer or cell of a list or lazy stack, in the order of the nodes.
struct Spot {
    enum Content {
        case node(Node)
        /// A row that is not built, by its place in `ids`.
        case skipped(Rows, Int)
        case run(RowRun)
    }
    let content: Content
    /// Its place in the content of the list or stack. In a grid, that of its whole line.
    var start, end: Double
    /// In a grid, the length of the cell alone.
    var own: Double?
    /// What it shows to the views before and after it.
    var edges = (EdgeKind.box, EdgeKind.box)
    /// The rows around one that is skipped.
    var outer: Cell?

    @MainActor func has(_ id: AnyHashable) -> Bool {
        switch content {
        case .node(let node): node.cell.has(id)
        case .skipped(let rows, let offset): rows.ids[offset] == id
        case .run(let run): run.start(of: id) != nil
        }
    }

    /// Where the row with this mark starts, if it is this one, around it or one of these.
    @MainActor fileprivate func start(of mark: Mark) -> Double? {
        var cell: Cell?
        switch content {
        case .node(let node): cell = node.cell
        case .skipped(let rows, let offset):
            if ObjectIdentifier(rows) == mark.rows, rows.ids[offset] == mark.id { return start }
            cell = outer
        case .run(let run): return ObjectIdentifier(run.rows) == mark.rows ? run.start(of: mark.id) : nil
        }
        while let known = cell {
            if let rows = known.rows, ObjectIdentifier(rows) == mark.rows, known.id == mark.id { return start }
            cell = known.outer
        }
        return nil
    }
}

/// Rows out of view that follow each other. They are placed as one, since a long list has thousands of them.
final class RowRun {
    let rows: Rows, offsets: Range<Int>
    /// Where each of them starts.
    let starts: ArraySlice<Double>
    init(_ rows: Rows, _ offsets: Range<Int>, starts: ArraySlice<Double>) { (self.rows, self.offsets, self.starts) = (rows, offsets, starts) }

    func start(at offset: Int) -> Double { starts[starts.startIndex + offset - offsets.lowerBound] }
    @MainActor func start(of id: AnyHashable) -> Double? { rows.offset(of: id).flatMap { offsets.contains($0) ? start(at: $0) : nil } }

    /// Each row that shows on its own, and one run on each side of them.
    @MainActor func split(in window: (start: Double, end: Double), isExact: Bool) -> [Spot] {
        func end(_ offset: Int) -> Double { start(at: offset) + rows.length(at: offset) }
        func isShown(_ offset: Int) -> Bool { isExact || Holding.shows(start(at: offset), end(offset), in: window) }
        func part(_ part: Range<Int>) -> [Spot] {
            guard let first = part.first, let last = part.last else { return [] }
            let from = starts.startIndex - offsets.lowerBound
            let run = RowRun(rows, part, starts: starts[from + part.lowerBound..<from + part.upperBound])
            return [Spot(content: .run(run), start: start(at: first), end: end(last))]
        }
        guard let first = offsets.first(where: isShown), let last = offsets.last(where: isShown) else { return part(offsets) }
        return part(offsets.lowerBound..<first)
            + (first...last).map { Spot(content: .skipped(rows, $0), start: start(at: $0), end: end($0)) }
            + part(last + 1..<offsets.upperBound)
    }
}

/// One row of one `ForEach`.
struct Mark: Hashable {
    let rows: ObjectIdentifier, id: AnyHashable
    init(_ rows: Rows, _ id: AnyHashable) { (self.rows, self.id) = (ObjectIdentifier(rows), id) }
}

extension Spot {
    private static func marks(_ cell: Cell?) -> [Mark] {
        var (cell, found) = (cell, [Mark]())
        while let known = cell {
            if let rows = known.rows as? Rows { found.append(Mark(rows, known.id)) }
            cell = known.outer
        }
        return found
    }

    /// The rows it belongs to, the innermost first.
    @MainActor var marks: [Mark] {
        switch content {
        case .skipped(let rows, let offset): return [Mark(rows, rows.ids[offset])] + Self.marks(outer)
        case .run(let run): return [Mark(run.rows, run.rows.ids[run.offsets.lowerBound])]
        case .node(let node): return Self.marks(node.cell)
        }
    }
}

/// The rows of a list or lazy stack and the part of its content to build them for.
struct Holding: RowPlacement {
    let key: ObjectIdentifier
    let spots: [Spot]
    let start, end: Double
    /// The start of its scroll view, which it moves with.
    let scroll: ScrollBox?, top: Double
    let isList: Bool
    @MainActor fileprivate func start(of mark: Mark) -> Double? {
        for spot in spots { if let start = spot.start(of: mark) { return start } }
        return nil
    }
    /// Whether each spot shows. One that doesn't includes the space around it, which the drawing can't know.
    fileprivate var seen: [(Bool, Spot)] {
        guard !isList else { return spots.map { (shows($0), $0) } }
        let shown = spots.map { shows($0) }
        return spots.indices.map { index in
            var spot = spots[index]
            if !shown[index], spot.end > spot.start {
                if index > 0, shown[index - 1] { spot.start = spots[index - 1].end }
                if index + 1 < spots.count { spot.end = max(spot.end, spots[index + 1].start) }
            }
            return (shown[index], spot)
        }
    }
    /// Whether it is a list whose rows are all as long as the ones not seen yet count.
    @MainActor var hasEqualRows: Bool {
        func isUsual(_ length: Double) -> Bool { abs(length - ListBox.row) < 0.01 }
        return isList && spots.allSatisfy { spot in
            if case .run(let run) = spot.content { run.offsets.allSatisfy { isUsual(run.rows.length(at: $0)) } } else { isUsual(spot.end - spot.start) }
        }
    }
    func shows(_ spot: Spot, from first: Double? = nil) -> Bool {
        Self.shows(first ?? spot.start, spot.end, in: (start, end))
    }
    static func shows(_ first: Double, _ last: Double, in window: (start: Double, end: Double)) -> Bool {
        last > first && last > window.start + 0.01 && first < window.end - 0.01
    }
}

extension Node {
    /// All views in this one: its children, those of a label, and those before, behind or masking it.
    var held: [[Node]] {
        var inside = [children, content].compactMap { $0 } + (parts ?? [])
        for step in steps {
            switch step {
            case .behind(let nodes, _), .front(let nodes, _), .mask(let nodes, _): inside.append(nodes)
            default: break
            }
        }
        return inside
    }
}

@MainActor final class Windows: Windowing {
    private var known: [[Identity]: Rows] = [:]
    private var container: ScrollSpot?
    /// The scroll views of the screen in front.
    private var scrolls: [ScrollBox] = []
    private struct Request {
        var id: AnyHashable?, anchor: UnitPoint?, spot: ScrollSpot?
        /// Where the content should start, instead of a view to show.
        var place: (x: Double?, y: Double?) = (nil, nil)
    }
    private var request: Request?
    private var later: [Request] = []
    /// The first row in view of each list or lazy stack, and its place. It stays in view when rows before it turn out longer.
    private var marks: [ObjectIdentifier: (row: Mark, start: Double)] = [:]
    /// How often the current screen was placed.
    private var passes = 0
    private(set) var isDue = false
    private var left: Set<[Identity]> = []
    private(set) var isLazyStack = false

    static func of(_ tree: ViewTree) -> Windows {
        if let windows = tree.windowing as? Windows { return windows }
        let windows = Windows()
        tree.windowing = windows
        return windows
    }

    /// Renders the rows of a list or lazy stack.
    static func rows(in tree: ViewTree, _ spot: ScrollSpot, isLazyStack: Bool = false, _ content: () -> [Node]) -> [Node] {
        let windows = of(tree)
        let outer = (tree.windows, windows.container, tree.tabs, tree.namesRows, windows.isLazyStack)
        (tree.windows, windows.container, tree.tabs, tree.namesRows, windows.isLazyStack) = (true, spot, nil, false, isLazyStack)
        defer { (tree.windows, windows.container, tree.tabs, tree.namesRows, windows.isLazyStack) = outer }
        return content()
    }

    func rows(at path: [Identity]) -> RowShowing {
        if let rows = known[path] { return rows }
        let average = container!.averages[path.count] as? Average ?? Average()
        container!.averages[path.count] = average
        let rows = Rows(average)
        known[path] = rows
        return rows
    }

    /// Rows that scroll out of view are gone before the new ones are built.
    func leave(_ tree: ViewTree) {
        if left.isEmpty { return }
        let gone = tree.shown.filter { left.contains($0.place) }
        if gone.isEmpty { return }
        tree.shown.removeAll { left.contains($0.place) }
        let isInBody = Host.buildingBody
        Host.buildingBody = false
        for view in gone { view.report.disappear?() }
        Host.buildingBody = isInBody
    }

    var place: Double? { scrolls.max(by: { $0.area < $1.area })?.place }

    #if VPHONE_EVENTUALLY
    /// Places the screen again in the next build.
    func look() { isDue = true }
    #endif
    func box(_ spot: ScrollSpot) -> ScrollBox? { scrolls.first { $0.spot === spot } }

    func scroll(to id: AnyHashable, anchor: UnitPoint?) {
        request = Request(id: id, anchor: anchor)
        isDue = true
    }

    /// Several scroll views can ask in one build.
    func scroll(_ spot: ScrollSpot, to id: AnyHashable, anchor: UnitPoint?) {
        ask(Request(id: id, anchor: anchor, spot: spot))
    }
    /// A place beyond the end stands for the end.
    func scroll(_ spot: ScrollSpot, to place: (x: Double?, y: Double?)) { ask(Request(spot: spot, place: place)) }
    private func ask(_ new: Request) {
        if request == nil { request = new } else { later.append(new) }
        isDue = true
    }

    private func finishRequest() {
        request = later.isEmpty ? nil : later.removeFirst()
        if request != nil { isDue = true }
    }

    func settle(_ nodes: [Node]) -> (nodes: [Node], hidden: Set<[Identity]>)? {
        isDue = false
        left = []
        var scenery = Scenery(nodes, finding: request?.id, in: request?.spot)
        if let request, request.id == nil {
            if let scroll = scenery.scrolls.first(where: { $0.spot === request.spot }) {
                (scroll.spot.x, scroll.spot.y) = (request.place.x ?? scroll.spot.x, request.place.y ?? scroll.spot.y)
                _ = scroll.clampSpot(byHand: true)
                scenery = Scenery(nodes, finding: nil)
            }
        } else if let request {
            guard let target = scenery.target else {
                finishRequest()
                return settle(nodes)
            }
            // Rows on the way may be longer or shorter than expected, so this repeats until none is missing.
            target.scroll.reveal(target.box, request.anchor)
            scenery = Scenery(nodes, finding: nil)
        }
        if scenery.scrolls.reduce(false, { $1.clampSpot() || $0 }) { scenery = Scenery(nodes, finding: nil) }
        scrolls = scenery.front

        var hiding: [ObjectIdentifier: Holding] = [:]
        var found: [ObjectIdentifier: (rows: Rows, wanted: Set<AnyHashable>, extents: [AnyHashable: Extent])] = [:]
        var isMissing = false
        for case let holding as Holding in scenery.holdings {
            hiding[holding.key] = holding
            var (isFirst, room, starts) = (true, 0.0, [Mark: Double]())
            /// The start of the line of a grid that has a place on the screen.
            var line: Double?
            if let scroll = holding.scroll, let (mark, start) = marks[holding.key],
               let now = holding.start(of: mark), abs(now - start) > 0.01 {
                scroll.shift(by: now - start)
                isMissing = true
            }
            marks[holding.key] = holding.spots.first { $0.end > holding.top + 0.01 }?.marks.first.map { mark in
                (mark, holding.start(of: mark)!)
            }
            /// Adds a spot to what the rows around it take up, whether or not it is built.
            func take(_ cell: Cell?, _ spot: Spot) {
                var cell = cell
                while let known = cell {
                    cell = known.outer
                    guard let rows = known.rows as? Rows else { continue }
                    rows.average.isList = holding.isList
                    let start = starts[Mark(rows, known.id)]
                    if start == nil { starts[Mark(rows, known.id)] = spot.start }
                    var extent = found[ObjectIdentifier(rows), default: (rows, [], [:])].extents[known.id] ?? Extent()
                    extent.length = max(extent.length, spot.own ?? spot.end - (start ?? spot.start))
                    if let own = spot.own { extent.cells.append(own) }
                    if start == nil { extent.first = spot.edges.0 }
                    extent.last = spot.edges.1
                    found[ObjectIdentifier(rows), default: (rows, [], [:])].extents[known.id] = extent
                    if holding.shows(spot, from: spot.own == nil ? start : nil) { found[ObjectIdentifier(rows)]!.wanted.insert(known.id) }
                }
            }
            for spot in holding.spots {
                let isShown = holding.shows(spot)
                switch spot.content {
                case .node(let node): take(node.cell, spot)
                case .run(let run):
                    run.rows.average.isList = holding.isList
                    if found[ObjectIdentifier(run.rows)] == nil { found[ObjectIdentifier(run.rows)] = (run.rows, [], [:]) }
                case .skipped(let rows, let offset):
                    rows.average.isList = holding.isList
                    // Before any row is known, build one to learn how long they are.
                    if isShown, isFirst { room = holding.end - max(spot.start, holding.start) }
                    let isBeside = spot.own != nil && line == spot.start
                    let isWanted = isShown && (isFirst || isBeside || rows.average.count > 0 && room > 0.01)
                    if isWanted {
                        (isFirst, isMissing) = (false, true)
                        if !isBeside { room -= rows.average.value }
                        line = spot.start
                    }
                    if found[ObjectIdentifier(rows)] == nil { found[ObjectIdentifier(rows)] = (rows, [], [:]) }
                    if isWanted { found[ObjectIdentifier(rows)]!.wanted.insert(rows.ids[offset]) }
                    take(spot.outer, spot)
                }
            }
        }
        let isNested = wantAll(nodes, seen: Set(found.keys))
        for (rows, wanted, extents) in found.values {
            // Other rows are placed by these lengths, and a row can hold a lazy stack of its own.
            if rows.learn(extents), passes < 20 { isMissing = true }
            rows.want(wanted, besides: extents, isSlow: passes > 10)
        }
        passes += 1
        guard !isMissing, !isNested else {
            // Later passes and rows of other lengths could still bring a row back.
            if passes == 1, !isNested, hiding.values.allSatisfy({ $0.hasEqualRows }) {
                var (hidden, kept): (Set<[Identity]>, Set<[Identity]>) = ([], [])
                _ = Self.prune(nodes, hiding, &hidden, &kept)
                left = hidden.subtracting(kept)
            }
            return nil
        }
        passes = 0
        finishRequest()
        marks = [:]

        var (hidden, left): (Set<[Identity]>, Set<[Identity]>) = ([], [])
        let result = Self.prune(nodes, hiding, &hidden, &left)
        return (result, hidden.subtracting(left))
    }

    /// Builds all rows that are sections, or that a stack inside of a row holds.
    private func wantAll(_ nodes: [Node], seen: Set<ObjectIdentifier>) -> Bool {
        var found = false
        for node in nodes {
            if let rows = (node.list as? SkipNote)?.rows, !seen.contains(ObjectIdentifier(rows)) {
                found = rows.wantAll() || found
            }
            if node.isSection {
                var cell = node.cell
                while let known = cell {
                    if let rows = known.rows as? Rows, rows.wantAll() { found = true }
                    cell = known.outer
                }
            }
            if let presentation = node.presentation { found = wantAll(presentation.backdrop, seen: seen) || found }
            for nodes in node.held { found = wantAll(nodes, seen: seen) || found }
        }
        return found
    }

    /// Puts one node in the place of rows out of view that follow each other.
    private static func prune(_ nodes: [Node], _ hiding: [ObjectIdentifier: Holding], _ hidden: inout Set<[Identity]>, _ left: inout Set<[Identity]>) -> [Node] {
        nodes.map { node in
            var node = node
            if let children = node.children {
                let holding = node.holder.flatMap { hiding[$0] }
                var spots = holding?.seen[...] ?? []
                node.children = holding.map { rows(children, inList: $0.isList, &spots, hiding, &hidden, &left) } ?? prune(children, hiding, &hidden, &left)
            }
            if let presentation = node.presentation {
                let copy = Presentation(style: presentation.style, next: presentation.next, dismiss: presentation.dismiss)
                copy.backdrop = prune(presentation.backdrop, hiding, &hidden, &left)
                node.presentation = copy
            }
            mark(node, &left)
            return node
        }
    }

    private static func rows(_ nodes: [Node], inList: Bool, _ spots: inout ArraySlice<(Bool, Spot)>, _ hiding: [ObjectIdentifier: Holding],
                             _ hidden: inout Set<[Identity]>, _ left: inout Set<[Identity]>) -> [Node] {
        var result: [Node] = []
        func skip(_ first: Spot, _ last: Spot, part: Note?) {
            if part == nil, let before = result.last?.list as? SkipNote, result.last?.row == nil, result.last?.kind == "skip" {
                before.end = last.end
            } else {
                result.append(Node(kind: "skip", extras: NodeExtrasBox(NodeExtras(row: part, list: SkipNote(from: first.start, to: last.end)))))
            }
        }
        for node in nodes {
            // The button and the views of a disclosure group are rows of the list too.
            if node.isSection || inList && node.holdsRows {
                var section = node
                section.children = rows(node.children ?? [], inList: inList, &spots, hiding, &hidden, &left)
                mark(node, &left)
                result.append(section)
            } else if node.kind == "skip", let run = node.list as? SkipNote {
                let taken = spots.prefix {
                    switch $0.1.content {
                    case .skipped(let rows, _): rows === run.rows
                    case .run(let part): part.rows === run.rows
                    case .node: false
                    }
                }
                spots = spots.dropFirst(taken.count)
                if let first = taken.first, let last = taken.last { skip(first.1, last.1, part: nil) }
            } else if let (isShown, spot) = spots.popFirst() {
                if isShown || spot.end <= spot.start {
                    result += prune([node], hiding, &hidden, &left)
                } else {
                    markAll(node, &hidden)
                    skip(spot, spot, part: node.partNote)
                }
            }
        }
        return result
    }

    private static func mark(_ node: Node, _ places: inout Set<[Identity]>) {
        var mark = node.appears
        while let found = mark {
            places.insert(found.place)
            mark = found.next
        }
    }

    private static func markAll(_ node: Node, _ places: inout Set<[Identity]>) {
        mark(node, &places)
        for child in node.held.joined() { markAll(child, &places) }
    }

    private func move(_ scroll: ScrollBox, by points: Double, in tree: ViewTree) {
        if let rules = scroll.spot.rules { rules.move(scroll, by: points, in: tree) } else { scroll.scroll(by: points) }
    }

    /// Runs `["scroll", text]` or `["scroll", points]` on the largest list or scroll view. Returns why it can't.
    func perform(_ step: [String], on tree: ViewTree) -> String? {
        guard let first = scrolls.max(by: { $0.area < $1.area }) else { return "Nothing to scroll: this screen has no list or scroll view" }
        if let points = Double(step[1]), points.isFinite {
            move(first, by: points, in: tree)
            isDue = true
            return nil
        }
        func isShown() -> Bool {
            tree.nodes.flatMap { $0.leaves() }.contains { $0.identifier == step[1] || $0.shows(step[1]) || $0.title == step[1] }
        }
        guard !isShown() else { return nil }
        // On to the end, and then from the start.
        for restarts in [false, true] {
            var place = restarts ? -Double.infinity : nil
            var count = 0
            while count < 1000, let scroll = scrolls.max(by: { $0.area < $1.area }) {
                let before = scroll.place
                count += 1
                if let start = place { scroll.scroll(by: start) } else { move(scroll, by: scroll.page, in: tree) }
                if place == nil, scroll.place == before { break }
                place = nil
                isDue = true
                if isShown() { return nil }
                if Host.unsupported != nil { return nil }
            }
        }
        return "\(step[1].debugDescription) does not show anywhere in the list or scroll view"
    }
}
