import Glibc

enum Identity: Hashable {
    case position(Int)
    case branch(Bool)
    case item(AnyHashable)
    case view(ObjectIdentifier)
    case screen(Int)
    case receiver
    case appear
}

#if VPHONE_COMBINE
struct Place {
    private let path: [Identity]
    private let depth: Int

    init(_ path: [Identity]) {
        self.path = path
        depth = path.count { if case .view = $0 { true } else { false } }
    }

    /// Whether this view's action runs before that of a view built later. A parent's body goes before its child
    /// views' bodies. In one body the last of several siblings goes first, and a view before its container.
    func runsBefore(later: Place) -> Bool {
        if depth != later.depth { return depth < later.depth }
        return path.count > later.path.count && path.starts(with: later.path)
    }
}
#endif

struct Appearance {
    let place: [Identity]
    let appear, disappear: (() -> Void)?
}

/// What views tell the tree while they are placed, besides their nodes. A view that is skipped tells it again.
struct Reports {
    /// Views with `.onAppear` or `.onDisappear`, in the reverse of the order in which they appear.
    var appearing: [Appearance] = []
    var links: [(key: [Identity], destination: () -> Group)] = []
    #if VPHONE_COMBINE
    var receivers: [Receivers.Built] = []
    #endif

    mutating func append(_ other: Reports) {
        if !other.appearing.isEmpty { appearing += other.appearing }
        if !other.links.isEmpty { links += other.links }
        #if VPHONE_COMBINE
        if !other.receivers.isEmpty { receivers += other.receivers }
        #endif
    }

    /// How far each list goes. Views only add behind the point where they started.
    struct Mark {
        fileprivate var appearing = 0, links = 0, receivers = 0
    }

    var end: Mark {
        var mark = Mark()
        (mark.appearing, mark.links) = (appearing.count, links.count)
        #if VPHONE_COMBINE
        mark.receivers = receivers.count
        #endif
        return mark
    }

    func added(since start: Mark) -> Reports {
        var new = Reports()
        if appearing.count > start.appearing { new.appearing = Array(appearing[start.appearing...]) }
        if links.count > start.links { new.links = Array(links[start.links...]) }
        #if VPHONE_COMBINE
        if receivers.count > start.receivers { new.receivers = Array(receivers[start.receivers...]) }
        #endif
        return new
    }

    /// Takes back the links of a screen, and what appeared on it when another screen covers it.
    mutating func removeLinks(since start: Mark) -> ArraySlice<(key: [Identity], destination: () -> Group)> {
        defer { links.removeSubrange(start.links...) }
        return links[start.links...]
    }
    mutating func removeAppearing(since start: Mark) { appearing.removeSubrange(start.appearing...) }
}

/// One view on screen: its state, what its body returned, and what that looked like when it was last placed.
@MainActor class Record {
    /// The place inside the parent, which includes the type.
    let key: [Identity]
    let depth: Int
    private unowned(unsafe) let parent: Record?

    fileprivate(set) var nodes: [Node] = []
    fileprivate var result = Group([])
    fileprivate var reports = Reports()
    fileprivate var choices = 0
    fileprivate var kept: [[Identity]: AnyObject] = [:]
    fileprivate var keptBefore: [[Identity]: AnyObject] = [:]

    fileprivate var bodyChanged = true
    fileprivate var resultChanged = false
    fileprivate var insideChanged = false

    private var children: [Record] = []
    private var before: [Record] = []
    private var next = 0
    private var places: [[Identity]: Int]?
    private var isPlaced = false
    /// Whether this view was on screen before the current build.
    private(set) var isRepeated = false

    // A record goes away on the main thread, like everything else that uses it.
    nonisolated(unsafe) private var readers: (body: Reader?, result: Reader?, watch: Reader?)

    fileprivate init(key: [Identity], depth: Int, parent: Record?) {
        self.key = key
        self.depth = depth
        self.parent = parent
    }

    deinit {
        readers.body?.stop()
        readers.result?.stop()
        readers.watch?.stop()
    }

    fileprivate func runBody() {}

    func reader(for part: Reading.Part) -> Reader {
        if let reader = part == .body ? readers.body : readers.result { return reader }
        let reader = Reader(self, part)
        if part == .body { readers.body = reader } else { readers.result = reader }
        return reader
    }

    /// Lasts as long as the view, for sources that keep telling it about changes.
    var watcher: Reader {
        if let reader = readers.watch { return reader }
        let reader = Reader(self, .body)
        readers.watch = reader
        return reader
    }

    fileprivate func mark(_ part: Reading.Part) {
        if part == .body { bodyChanged = true } else { resultChanged = true }
        var above = parent
        while let record = above, !record.insideChanged {
            record.insideChanged = true
            above = record.parent
        }
    }

    fileprivate var isMarked: Bool { bodyChanged || resultChanged || insideChanged }

    /// Runs the body if it is out of date, and then `place` for its result. Earlier reads count until the new ones
    /// are known, so that a change in between is not lost.
    fileprivate func update(_ place: (Group) -> [Node]) {
        let outer = (Reading.record, Reading.part)
        defer { (Reading.record, Reading.part) = outer }
        Reading.record = self
        let runsBody = bodyChanged
        (bodyChanged, resultChanged, insideChanged) = (false, false, false)
        if runsBody {
            let last = readers.body
            readers.body = nil
            Reading.part = .body
            runBody()
            last?.stop()
        }
        let last = readers.result
        readers.result = nil
        Reading.part = .result
        (before, children, next, places) = (children, [], 0, nil)
        for child in before { child.isPlaced = false }
        (keptBefore, kept) = (kept, [:])
        nodes = place(result)
        isRepeated = true
        (before, places, keptBefore) = ([], nil, [:])
        last?.stop()
    }

    /// The child that was at this place before. Usually that is the one after the child placed last.
    fileprivate func child(at key: ArraySlice<Identity>) -> Record? {
        while next < before.count, before[next].isPlaced { next += 1 }
        if next < before.count, before[next].key.elementsEqual(key) {
            next += 1
            return before[next - 1]
        }
        guard !before.isEmpty else { return nil }
        if places == nil { places = Dictionary(before.enumerated().map { ($1.key, $0) }, uniquingKeysWith: { a, _ in a }) }
        guard let index = places?[Array(key)], !before[index].isPlaced else { return nil }
        next = index + 1
        return before[index]
    }

    fileprivate func append(_ child: Record) {
        child.isPlaced = true
        children.append(child)
    }
}

private final class ViewRecord<V: View>: Record {
    private var view: V
    private var cells: [AnyObject] = []

    init(_ view: V, key: [Identity], depth: Int, parent: Record?, in tree: ViewTree) {
        self.view = view
        super.init(key: key, depth: depth, parent: parent)
        attach(in: tree)
    }

    /// Takes the view that the parent built this time. The last one stays if the parent passed the same values.
    func take(_ new: V, in tree: ViewTree) {
        #if VPHONE_HOT
        if tree.isRedrawing { Inputs.checkObjects(of: view, new) } else if Inputs.isSame(view, new) { return }
        #else
        guard !Inputs.isSame(view, new) else { return }
        #endif
        view = new
        attach(in: tree)
        bodyChanged = true
    }

    private func attach(in tree: ViewTree) {
        let outer = Reading.record
        defer { Reading.record = outer }
        Reading.record = self
        Inputs.forEachProperty(of: view) { index, property, address in
            let cell = property.attach(address, index < cells.count ? cells[index] : nil, tree)
            if index < cells.count { cells[index] = cell } else { cells.append(cell) }
        }
    }

    override func runBody() {
        let view = view
        result = Reading.track { view.body.group }
    }
}

/// The views on screen. It runs a view's body again only when something the body read has changed, or its parent
/// passed other values. See "What redraws" in README.md.
@MainActor final class ViewTree {
    private var root: Record!
    private(set) var path: [Identity] = []
    var reports = Reports()
    private var choices = 0
    private var shown: [Appearance] = []
    var screen: NavigationScreen?
    weak var focus: FieldFocus? {
        didSet {
            guard oldValue !== focus else { return }
            oldValue?.draft = nil
            oldValue?.changed()
            focus?.changed()
        }
    }
    /// Runs every body in each build, for checking that skipping views shows the same screens.
    var rebuildsAll = getenv("VPHONE_REBUILD") != nil
    #if VPHONE_HOT
    /// Set while the screen is built for the first time after `--hot` loaded new code. See Redraw.swift.
    var isRedrawing = false
    #endif

    init(_ root: any View) {
        func record<V: View>(_ view: V) -> Record { ViewRecord(view, key: [], depth: 0, parent: nil, in: self) }
        self.root = record(root)
    }

    #if VPHONE_COMBINE
    let receivers = Receivers()

    func report(_ receiver: any Subscribing) { reports.receivers.append((Place(path), receiver)) }
    #endif

    func report(link destination: @escaping () -> Group) { reports.links.append((path, destination)) }

    /// Marks the views whose reads are out of date.
    private func mark() {
        for reader in Changes.shared.take() { reader.record?.mark(reader.part) }
    }

    var nodes: [Node] {
        #if VPHONE_COMBINE
        receivers.deliver()
        #endif
        mark()
        guard root.isMarked || rebuildsAll else { return root.nodes }
        var cause = ""
        for _ in 0..<100 {
            build()
            cause = "A view changes a value each time it is built"
            var again = false
            #if VPHONE_COMBINE
            if receivers.subscribe(reports.receivers, showing: root.nodes) {
                again = true
                cause = "onReceive gets a new value each time the view is built"
            }
            #endif
            if runAppearing(), !again {
                again = true
                cause = "onAppear or onDisappear changes the views each time it runs"
            }
            mark()
            guard root.isMarked || rebuildsAll && again else { return root.nodes }
        }
        Host.unsupported = cause + ", so the view never settles."
        return root.nodes
    }

    /// Runs the actions of views that were not on the previous screen, then of those that left it.
    private func runAppearing() -> Bool {
        let appearing = reports.appearing
        guard !appearing.isEmpty || !shown.isEmpty else { return false }
        let (before, now) = (Set(shown.map(\.place)), Set(appearing.map(\.place)))
        let actions = appearing.reversed().filter { !before.contains($0.place) }.compactMap(\.appear)
            + shown.filter { !now.contains($0.place) }.compactMap(\.disappear)
        shown = appearing
        for action in actions { action() }
        return !actions.isEmpty
    }

    /// Later siblings report first, and a view after what it holds, unless that includes an `if` or a `ForEach`.
    func render(_ group: Group, onAppear appear: (() -> Void)? = nil, onDisappear disappear: (() -> Void)? = nil) -> [Node] {
        path.append(.appear)
        defer { path.removeLast() }
        let (start, before) = (reports.appearing.count, choices)
        let nodes = render(group)
        reports.appearing.insert(Appearance(place: path, appear: appear, disappear: disappear),
                                 at: choices == before ? start : reports.appearing.count)
        return nodes
    }

    private func build() {
        Host.buildingBody = true
        defer { Host.buildingBody = false }
        place(root)
        if let focus, !Self.contains(focus, in: root.nodes) {
            self.focus = nil
            mark()
            place(root)
        }
    }

    private static func contains(_ field: FieldFocus, in nodes: [Node]) -> Bool {
        nodes.contains { $0.focus === field || contains(field, in: $0.children ?? []) }
    }

    /// Brings a view up to date, or only repeats what it reported last time.
    private func place(_ record: Record) {
        if record === root { reports = Reports() }
        if rebuildsAll { record.bodyChanged = true }
        guard record.isMarked else {
            reports.append(record.reports)
            choices += record.choices
            return
        }
        let (start, before) = (reports.end, choices)
        record.update { render($0) }
        record.reports = reports.added(since: start)
        record.choices = choices - before
    }

    func render(_ group: Group, at identity: Identity? = nil) -> [Node] {
        switch group.content {
        case .ready(let nodes): return nodes
        case .deferred(let build):
            guard let identity else { return build(self) }
            path.append(identity)
            defer { path.removeLast() }
            switch identity {
            case .branch, .item: choices += 1
            default: break
            }
            return build(self)
        }
    }

    /// Renders the group at its own place and keeps the object that belongs there while the view stays.
    func keep<T: AnyObject>(beside group: Group, _ update: (T?) -> T) -> [Node] {
        path.append(.receiver)
        defer { path.removeLast() }
        if let record = Reading.record {
            let key = Array(path[record.depth...])
            record.kept[key] = update(record.keptBefore[key] as? T)
        }
        return render(group)
    }

    func watch(_ object: some ObservableObject) -> Watch { Watch(object, for: Reading.record!.watcher) }

    func child<V: View>(_ view: V) -> [Node] {
        path.append(.view(ObjectIdentifier(V.self)))
        defer { path.removeLast() }
        guard !(V.self is any CustomReflectable.Type) else {
            Host.unsupported = "Cannot identify @State properties of a child with a custom mirror."
            return []
        }
        let parent = Reading.record!
        let key = path[parent.depth...]
        let record: Record
        if let found = parent.child(at: key) as? ViewRecord<V> {
            found.take(view, in: self)
            record = found
        } else {
            record = ViewRecord(view, key: Array(key), depth: path.count, parent: parent, in: self)
        }
        parent.append(record)
        place(record)
        return record.nodes
    }
}
