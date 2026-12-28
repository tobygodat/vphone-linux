import Glibc

enum Identity: Hashable {
    case position(Int)
    case branch(Bool)
    case item(AnyHashable)
    case view(ObjectIdentifier)
    case screen(Int)
    case receiver
    case appear
    case id(AnyHashable)
    case beside
    case presented(AnyHashable)

    /// Whether it only sets what a modifier adds apart from its view.
    var isModifier: Bool {
        switch self {
        case .receiver, .appear, .beside: true
        default: false
        }
    }

    #if VPHONE_EVENTUALLY
    /// Whether views at this place can come and go.
    var isChosen: Bool {
        switch self {
        case .branch, .item, .id, .screen, .presented: true
        default: false
        }
    }
    #endif
}

/// What a view asks to happen once the screen is built.
struct Report {
    /// Handed to `update` on the next screen, if the view is still there.
    var value: Any?
    var appear: (() -> Void)?
    var disappear: (() -> Void)?
    var update: ((Any?) -> (() -> Void)?)?
    /// Of several around the same view, the outer one goes first. Otherwise the inner one does.
    var outerFirst = false
    /// Whether that is so for changes alone, and it appears in the usual order.
    var appearsInOrder = false
    /// Whether this is `onAppear` or `onDisappear`, which a navigation screen that takes over from another one skips.
    var isAppearance = false
}

struct Reporter {
    let place: [Identity]
    let report: Report

    /// Whether this is around the same view as the other, only further out.
    static func isAround(_ place: [Identity], _ other: [Identity]) -> Bool {
        other.count > place.count && other[place.count...].allSatisfy(\.isModifier) && other.starts(with: place)
    }

    static func choices(_ place: [Identity]) -> Int {
        place.count { if case .branch = $0 { true } else if case .item = $0 { true } else { false } }
    }

    /// Whether this view hears of a change before the other. What an `if` or a `ForEach` holds goes last. Before
    /// that, a view goes after what it holds, and the last of several siblings goes first.
    func updates(before other: Reporter) -> Bool {
        let (mine, others) = (Self.choices(place), Self.choices(other.place))
        if mine != others { return mine < others }
        for (a, b) in zip(place, other.place) where a != b {
            if case .position(let a) = a, case .position(let b) = b { return a > b }
            return false
        }
        return report.outerFirst && other.report.outerFirst ? place.count < other.place.count : place.count > other.place.count
    }
}

/// The order in which the views of each navigation screen go when another screen covers it, and when it comes back. That is
/// the order in which they first appeared, except for what came later.
struct Arrivals {
    private var screens: [[Identity]: [[Identity]]] = [:]

    private static func screen(_ place: [Identity]) -> [Identity]? {
        place.lastIndex { if case .screen = $0 { true } else { false } }.map { Array(place[...$0]) }
    }

    /// Takes the views on show, in the order in which they would appear now.
    mutating func note(_ views: some Sequence<Reporter>) {
        var found: [[Identity]: [[Identity]]] = [:]
        for view in views { if let screen = Self.screen(view.place) { found[screen, default: []].append(view.place) } }
        for (screen, places) in found {
            guard let known = screens[screen] else {
                screens[screen] = places
                continue
            }
            if known.count == places.count, Set(known) == Set(places) { continue }
            screens[screen] = Self.merge(places, into: known)
        }
    }

    private static func merge(_ places: [[Identity]], into known: [[Identity]]) -> [[Identity]] {
        var result = known, old = Set(known), isSwitched = false
        for place in places where !old.contains(place) {
            old.insert(place)
            let last = place.lastIndex { if case .branch = $0 { true } else if case .item = $0 { true } else { false } }
            if let last, case .branch(let isTrue) = place[last],
               let index = result.firstIndex(where: { $0.starts(with: place[..<last] + [.branch(!isTrue)]) }) {
                // The other views of an `if` take the place of those they replace.
                result.insert(place, at: index)
                isSwitched = true
            } else if last != nil {
                // A new row follows the views around it.
                let around = result.lastIndex { place.starts(with: $0) }
                result.insert(place, at: around.map { $0 + 1 } ?? 0)
            } else {
                result.append(place)
            }
        }
        let now = Set(places)
        result.removeAll { !now.contains($0) }
        guard isSwitched, let first = places.firstIndex(where: { Reporter.choices($0) > 0 }) else { return result }
        // What follows the last `if` or `ForEach` of the screen goes last then.
        let after = Set(places[..<first].filter { place in !places[first...].contains { $0.starts(with: place) } })
        return result.filter { !after.contains($0) } + result.filter { after.contains($0) }
    }

    mutating func forget(_ screen: [Identity]) {
        screens = screens.filter { !$0.key.starts(with: screen) }
    }

    /// Puts the views of each screen in this order.
    func sorted(_ views: [Reporter]) -> [Reporter] {
        var result = views
        for (screen, places) in screens {
            let indices = views.indices.filter { Self.screen(views[$0].place) == screen }
            if indices.count < 2 { continue }
            let ranks = Dictionary(places.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
            let ordered = indices.sorted { (ranks[views[$0].place] ?? .max, $0) < (ranks[views[$1].place] ?? .max, $1) }
            for (index, from) in zip(indices, ordered) { result[index] = views[from] }
        }
        return result
    }
}

/// What views tell the tree while they are placed, besides their nodes. A view that is skipped tells it again.
struct Reports {
    /// Views with `.onAppear`, `.onChange` and the like, in the reverse of the order in which they appear.
    var appearing: [Reporter] = []
    /// Joined rather than listed, so a view that runs again starts with none and adds its own to these.
    var preferences = PreferenceValues()
    /// Screens that the views show over their own.
    var presented: [Node] = []
    /// What the views put in the bars of their navigation screen.
    var bars: [BarItem] = []
    var links: [Way] = []
    #if VPHONE_COMBINE
    var receivers: [Receivers.Built] = []
    #endif

    mutating func append(_ other: Reports) {
        if !other.appearing.isEmpty { appearing += other.appearing }
        if !other.links.isEmpty { links += other.links }
        preferences.add(other.preferences)
        if !other.presented.isEmpty { presented += other.presented }
        if !other.bars.isEmpty { bars += other.bars }
        #if VPHONE_COMBINE
        if !other.receivers.isEmpty { receivers += other.receivers }
        #endif
    }

    /// How far each list goes. Views only add behind the point where they started.
    struct Mark {
        fileprivate var appearing = 0, links = 0, receivers = 0, presented = 0, bars = 0
    }

    var end: Mark {
        var mark = Mark()
        (mark.appearing, mark.links, mark.presented) = (appearing.count, links.count, presented.count)
        mark.bars = bars.count
        #if VPHONE_COMBINE
        mark.receivers = receivers.count
        #endif
        return mark
    }

    func added(since start: Mark) -> Reports {
        var new = Reports()
        if appearing.count > start.appearing { new.appearing = Array(appearing[start.appearing...]) }
        if links.count > start.links { new.links = Array(links[start.links...]) }
        if presented.count > start.presented { new.presented = Array(presented[start.presented...]) }
        if bars.count > start.bars { new.bars = Array(bars[start.bars...]) }
        #if VPHONE_COMBINE
        if receivers.count > start.receivers { new.receivers = Array(receivers[start.receivers...]) }
        #endif
        return new
    }

    /// Takes back the links of a screen, and what appeared on it when another screen covers it.
    mutating func removeLinks(since start: Mark) -> ArraySlice<Way> {
        defer { links.removeSubrange(start.links...) }
        return links[start.links...]
    }
    mutating func removeBars(since start: Mark) -> [BarItem] {
        let items = bars[start.bars...]
        bars.replaceSubrange(start.bars..., with: items.filter(\.isLost))
        return items.filter { !$0.isLost }
    }
    mutating func setInnerBars(since start: Mark) { for index in start.bars..<bars.count { bars[index].isInner = true } }
    mutating func removePresented(since start: Mark) -> [Node] {
        defer { presented.removeSubrange(start.presented...) }
        return Array(presented[start.presented...])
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
    fileprivate var skipping: [(path: ArraySlice<Identity>, rows: RowShowing)] = []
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

    fileprivate func runBody(in tree: ViewTree) {}
    /// Hands on values that a view further out passed down.
    fileprivate func take(_ environment: EnvironmentValues, in tree: ViewTree) {}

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

    func mark(_ part: Reading.Part) {
        if part == .body { bodyChanged = true } else { resultChanged = true }
        var above = parent
        while let record = above, !record.insideChanged {
            record.insideChanged = true
            above = record.parent
        }
    }

    #if VPHONE_HOT
    /// Whether this view or one inside it has state that goes away with it.
    fileprivate var hasState: Bool { children.contains { $0.hasState } }
    #endif

    /// What this view waits for before it is built again.
    fileprivate var waitsFor: (mark: PlaceMark, held: () -> Void)?
    /// Whether its parent passed it something new. Its own changes need no other size.
    fileprivate var isNew = true
    func wake() { mark(.body) }

    fileprivate var isMarked: Bool { bodyChanged || resultChanged || insideChanged }

    /// Runs the body if it is out of date, and then `place` for its result. Earlier reads count until the new ones
    /// are known, so that a change in between is not lost.
    fileprivate func update(in tree: ViewTree, _ place: (Group) -> [Node]) {
        let outer = (Reading.record, Reading.part)
        defer { (Reading.record, Reading.part) = outer }
        Reading.record = self
        let runsBody = bodyChanged
        isNew = false
        (bodyChanged, resultChanged, insideChanged) = (false, false, false)
        if runsBody {
            let last = readers.body
            readers.body = nil
            Reading.part = .body
            runBody(in: tree)
            last?.stop()
        }
        let last = readers.result
        readers.result = nil
        Reading.part = .result
        (before, children, next, places) = (children, [], 0, nil)
        for child in before { child.isPlaced = false }
        (keptBefore, kept) = (kept, [:])
        skipping = []
        nodes = place(result)
        if !skipping.isEmpty { keepSkipped() }
        #if VPHONE_HOT
        if tree.isRedrawing, before.contains(where: { !$0.isPlaced && $0.hasState }) {
            Host.unsupported = "A child view would lose its state."
        }
        #endif
        isRepeated = true
        (before, places, keptBefore) = ([], nil, [:])
        last?.stop()
    }

    /// The state of a row outlasts its time out of view.
    private func keepSkipped() {
        func isSkipped(_ key: [Identity]) -> Bool {
            skipping.contains { path, rows in
                guard key.count > path.count, key.starts(with: path), case .item(let id) = key[path.count] else { return false }
                return rows.isSkipped(id)
            }
        }
        for child in before where !child.isPlaced && isSkipped(child.key) {
            child.isPlaced = true
            children.append(child)
        }
        for (key, object) in keptBefore where kept[key] == nil && isSkipped(key) { kept[key] = object }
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
    private var environment: EnvironmentValues
    private var readsEnvironment = false
    #if VPHONE_EVENTUALLY
    private var mover: Mover?
    #endif

    init(_ view: V, key: [Identity], depth: Int, parent: Record?, in tree: ViewTree) {
        self.view = tree.isStill ? Inputs.fresh(view) : Inputs.unshared(view)
        environment = tree.environment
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
        #if VPHONE_EVENTUALLY
        Motion.current?.retarget(&mover, from: view, to: new, for: self)
        #endif
        view = tree.isStill ? Inputs.fresh(new) : Inputs.unshared(new)
        attach(in: tree)
        (bodyChanged, isNew) = (true, true)
    }

    private func attach(in tree: ViewTree) {
        let outer = Reading.record
        defer { Reading.record = outer }
        Reading.record = self
        Inputs.forEachProperty(of: view) { index, property, address in
            let cell = property.attach(address, index < cells.count ? cells[index] : nil, tree)
            if index < cells.count { cells[index] = cell } else { cells.append(cell) }
            if cell is EnvironmentReader { readsEnvironment = true }
        }
    }

    override func take(_ environment: EnvironmentValues, in tree: ViewTree) {
        guard self.environment.storage !== environment.storage else { return }
        self.environment = environment
        resultChanged = true
        guard readsEnvironment else { return }
        let outer = Reading.record
        defer { Reading.record = outer }
        Reading.record = self
        for case let reader as EnvironmentReader in cells where reader.take(environment, in: tree) { bodyChanged = true }
    }

    #if VPHONE_HOT
    override var hasState: Bool {
        cells.contains { !($0 is EnvironmentReader || $0 is Watch || $0 is Outside) } || super.hasState
    }
    #endif

    override func runBody(in tree: ViewTree) {
        // The same view may stand in two places, and its body has to read the values of this one.
        if readsEnvironment, isRepeated { attach(in: tree) }
        #if VPHONE_EVENTUALLY
        let view = mover?.moved(view) ?? view
        #else
        let view = view
        #endif
        result = Reading.track { Inputs.updated(view).body.group }
    }
}

/// The views on screen. It runs a view's body again only when something the body read has changed, or its parent
/// passed other values. See "What redraws" in README.md.
@MainActor final class ViewTree {
    private var root: Record!
    private(set) var path: [Identity] = []
    var reports = Reports()
    var choices = 0
    private var shown: [Reporter] = []
    private(set) var environment = EnvironmentValues()
    let tasks = RunningTasks()
    private(set) var level = PresentationSlot()
    /// Whether the views being built belong to a navigation screen, which has bars.
    var hasBars = false
    /// The `TabView` whose tabs are being built, and the tag of the view being built.
    var tabs: Source?
    var tag: AnyHashable?
    /// The badge of the tab being built.
    var badge: Badge?
    /// Whether a `ForEach` gives its rows their IDs as tags, for a `Picker`.
    var namesRows = false
    /// Makes a section from a title and rows, while the views of a list are built.
    var section: ((Node?, [Node]) -> Node)?
    let focusChange = Source()
    var screen: NavigationScreen?
    /// Set by Back and `dismiss`, where the screen below appears before any `onChange` runs.
    var isGoingBack = false
    var rowActions: RowActing?
    /// Set once a view has a gesture.
    var touching: Touching?
    var windowing: Windowing?
    #if VPHONE_EVENTUALLY
    /// Set once there is a scroll view.
    var panning: Panning?
    #endif
    /// Set once a view asks where it is.
    var geometry: Settling?
    /// Whether the views being placed are rows of a list or lazy stack.
    var windows = false
    /// Whether a scroll reader may look for a row.
    var namesCells = false
    /// The screen as it shows, without the rows out of view.
    private var screenNodes: [Node] = []
    private var hidden: Set<[Identity]> = []
    /// The places of tabs and navigation screens that are built but not on show, and of those that came back since the
    /// last actions.
    private var hiddenPlaces: Set<[Identity]> = [], returnedPlaces: Set<[Identity]> = []
    /// The screens that navigation stacks closed since the last actions ran, from the root up.
    var poppedScreens: [[Identity]] = []
    private var arrivals = Arrivals()
    /// Places in navigation stacks where another screen took over since the last actions ran.
    var replacedScreens: Set<[Identity]> = []
    /// Set once a view is a slider, stepper or picker.
    var adjusting: Adjusting?
    /// Set once a view uses `preferredColorScheme`.
    var settleScheme: (@MainActor (ViewTree) -> Bool)?
    /// Set whenever the app says where the focus goes, also if it stays.
    var choseFocus = false
    weak var focus: FieldFocus? {
        didSet {
            choseFocus = true
            guard oldValue !== focus else { return }
            oldValue?.draft = nil
            oldValue?.state.changed()
            focus?.state.changed()
            focusChange.changed()
        }
    }
    /// Runs every body in each build, for checking that skipping views shows the same screens.
    var rebuildsAll = getenv("VPHONE_REBUILD") != nil
    #if VPHONE_HOT
    /// Set while the screen is built for the first time after `--hot` loaded new code. See Redraw.swift.
    var isRedrawing = false
    #endif

    /// Whether it is drawn once for a picture. Its views may be on the screen too, and leave the state and environment of
    /// those alone.
    let isStill: Bool

    init(_ root: any View, isStill: Bool = false) {
        self.isStill = isStill
        if !isStill, Appearance.scheme == .dark { Appearance.apply(to: self) }
        func record<V: View>(_ view: V) -> Record { ViewRecord(view, key: [], depth: 0, parent: nil, in: self) }
        self.root = record(root)
    }

    #if VPHONE_COMBINE
    let receivers = Receivers()

    func report(_ receiver: any Subscribing) { reports.receivers.append((path, receiver)) }
    #endif

    func skips(_ rows: RowShowing) {
        if let record = Reading.record { record.skipping.append((path[record.depth...], rows)) }
    }

    /// Leaves out the rows out of view, and builds those that came into view.
    private func settleRows() {
        defer { geometry?.rest() }
        var unsettled = 0
        for _ in 0..<50 {
            if windowing == nil { screenNodes = root.nodes }
            let settled = windowing?.settle(root.nodes)
            if let settled { (screenNodes, hidden) = settled } else if let left = windowing?.left, !left.isEmpty { leave(left) }
            // Rows inside a reader that still waits are not built, so after a while the reader goes first.
            unsettled = windowing == nil || settled != nil ? 0 : unsettled + 1
            if unsettled == 0 || unsettled > 2, geometry?.settle(root.nodes) != true, unsettled == 0 { return }
            mark()
            construct()
        }
        Host.unsupported = "The rows in view or the content of a GeometryReader never settle."
    }

    /// Rows that scroll out of view are gone before the new ones are built.
    private func leave(_ places: Set<[Identity]>) {
        let gone = shown.filter { places.contains($0.place) }
        if gone.isEmpty { return }
        shown.removeAll { places.contains($0.place) }
        let isInBody = Host.buildingBody
        Host.buildingBody = false
        for view in gone { view.report.disappear?() }
        Host.buildingBody = isInBody
    }

    /// Marks the views whose reads are out of date. Returns whether the app's main thread changed anything.
    @discardableResult private func mark() -> Bool {
        Outside.lookAll()
        let changes = Changes.shared.take()
        for reader in changes.readers { reader.record?.mark(reader.part) }
        return changes.isOwn
    }

    /// The views of a still tree, before the actions of the views in it.
    var still: [Node] {
        let isInBody = Host.buildingBody
        defer { Host.buildingBody = isInBody }
        if !isInBody { mark() }
        build()
        return screenNodes
    }

    /// Runs what the views of a still tree do when they appear.
    func appear() {
        _ = runAppearing()
        _ = nodes
    }

    /// The screen with the rows that are built but out of view.
    var builtNodes: [Node] { root.nodes }

    var nodes: [Node] {
        #if VPHONE_COMBINE
        // What is told at the end of an action may send values.
        Outside.lookAll()
        receivers.deliver()
        #endif
        mark()
        if !root.isMarked && !rebuildsAll && windowing?.isDue != true {
            guard tasks.rest() else { return screenNodes }
            mark()
            guard root.isMarked else { return screenNodes }
        }
        var cause = ""
        #if VPHONE_HOT
        var turn = -1
        #endif
        var (own, others) = (0, 0)
        while own < 100 {
            #if VPHONE_HOT
            turn += 1
            #endif
            if root.isMarked || rebuildsAll { build() } else { settleRows() }
            cause = "A view changes a value each time it is built"
            var again = false
            #if VPHONE_COMBINE
            receivers.hasReceived = false
            #endif
            let acted = runAppearing()
            #if VPHONE_COMBINE
            if receivers.hasReceived {
                again = true
                cause = "onReceive gets a new value each time the view is built"
            }
            #endif
            if acted, !again {
                again = true
                cause = "onAppear, onDisappear, onChange or onPreferenceChange changes the views each time it runs"
            }
            #if VPHONE_HOT
            if isRedrawing, turn == 0, again {
                Host.unsupported = "The new code would run an action again, such as that of onAppear, onChange or onReceive."
                return screenNodes
            }
            #endif
            if tasks.rest(), !again {
                again = true
                cause = "A task changes the views each time they are built"
            }
            let isOwn = mark()
            let isDue = windowing?.isDue == true
            guard root.isMarked || rebuildsAll && again || isDue else { return screenNodes }
            // Another thread may go on for as long as it likes. The next build shows what it does after this one.
            if again || isOwn || isDue { own += 1 } else { others += 1 }
            if others == 100 { return screenNodes }
        }
        Host.unsupported = cause + ", so the view never settles."
        return screenNodes
    }

    /// Runs the actions of views that were not on the previous screen, then of those that left it.
    private func runAppearing() -> Bool {
        let appearing = hidden.isEmpty ? reports.appearing : reports.appearing.filter { !hidden.contains($0.place) }
        let popped = poppedScreens
        poppedScreens = []
        #if VPHONE_COMBINE
        var waiting = receivers.waiting(reports.receivers)
        let isReceiving = !waiting.isEmpty
        // The last action of these hands over what they sent meanwhile.
        var others = isReceiving ? waiting.count + 1 : 0
        #else
        let isReceiving = false
        var others = 0
        #endif
        guard !appearing.isEmpty || !shown.isEmpty || isReceiving else { return false }
        var before: [[Identity]: Report] = [:]
        for view in shown { before[view.place] = view.report }
        let now = Set(appearing.map(\.place))
        let replaced = replacedScreens
        replacedScreens = []
        func isReplaced(_ view: Reporter) -> Bool {
            guard view.report.isAppearance, !replaced.isEmpty,
                  let screen = view.place.lastIndex(where: { if case .screen = $0 { true } else { false } }),
                  replaced.contains(Array(view.place[...screen])) else { return false }
            // Only what holds the whole screen.
            return view.place[screen...].allSatisfy {
                switch $0 {
                case .position, .branch, .item, .presented: false
                default: true
                }
            }
        }
        var changes: [(view: Reporter, action: () -> Void)] = []
        var actions: [(place: [Identity], run: () -> Void)] = [], returning: [Reporter] = []
        var hasNew = false
        #if VPHONE_COMBINE
        func receive(_ receiver: any Subscribing) -> () -> Void { { [receivers] in receivers.start(receiver) } }
        #endif
        let back = returnedPlaces
        returnedPlaces = []
        for view in appearing.reversed() {
            if let last = before[view.place] {
                if let action = view.report.update?(last.value) { changes.append((view, action)) }
            } else if view.report.outerFirst, !view.report.appearsInOrder {
                if let action = view.report.appear { changes.append((view, action)) }
            } else if let action = view.report.appear, !isReplaced(view) {
                hasNew = true
                if Self.isInside(back, view) { returning.append(view) } else { actions.append((view.place, action)) }
            }
        }
        #if VPHONE_COMBINE
        // An `onReceive` counts as a change. Two kinds of new ones wait for `onAppear`: one around a view that has an action
        // of its own and holds others with actions, and one inside an `if` or a `ForEach`.
        if !actions.isEmpty, waiting.contains(where: \.receiver.isNew) {
            waiting.removeAll { place, receiver in
                guard receiver.isNew, let last = actions.lastIndex(where: { Reporter.isAround(place, $0.place) }),
                      appearing.contains(where: { $0.place.starts(with: place) && !Reporter.isAround(place, $0.place) && $0.place != place }) else { return false }
                actions.insert((place, receive(receiver)), at: last + 1)
                return true
            }
            let inside = waiting.filter { $0.receiver.isNew && Reporter.choices($0.place) > 0 }.map { Reporter(place: $0.place, report: Report()) }
                .sorted { $0.updates(before: $1) }
            for view in inside {
                let receiver = waiting.remove(at: waiting.firstIndex { $0.place == view.place }!).receiver
                let index = actions.firstIndex { !view.place.starts(with: $0.place) || $0.place == view.place || Reporter.isAround($0.place, view.place) } ?? actions.count
                actions.insert((view.place, receive(receiver)), at: index)
            }
        }
        let received = waiting.map { place, receiver in (view: Reporter(place: place, report: Report()), action: receive(receiver)) }
        if !isGoingBack { changes += received }
        #endif
        if hasNew { arrivals.note(appearing.reversed()) }
        var acting = actions.map(\.run)
        acting += Self.innerFirst(arrivals.sorted(returning)).compactMap(\.report.appear)
        if changes.count > 1 {
            // Preferences come before anything else.
            changes = [true, false].flatMap { first in
                changes.filter { $0.view.report.outerFirst == first }.sorted { $0.view.updates(before: $1.view) }
            }
        }
        let left = shown.filter { !now.contains($0.place) && !isReplaced($0) }
        func isPopped(_ view: Reporter) -> Bool { popped.contains { view.place.starts(with: $0) } }
        var gone = (left.filter { !Self.isInside(hiddenPlaces, $0) && !isPopped($0) }
            + Self.innerFirst(arrivals.sorted(left.reversed().filter { Self.isInside(hiddenPlaces, $0) && !isPopped($0) }))).compactMap(\.report.disappear)
        // Each screen that a stack closes goes on its own, with its tasks. Those below the top one go before others appear.
        var covered: [() -> Void] = []
        for (index, screen) in popped.enumerated() {
            let views = Self.innerFirst(left.reversed().filter { $0.place.starts(with: screen) }).compactMap(\.report.disappear)
            if views.isEmpty { continue }
            let leaves: [() -> Void] = [{ [tasks] in tasks.cancel() }] + views
            others += 1
            arrivals.forget(screen)
            if index < popped.count - 1 { covered += leaves } else { gone += leaves }
        }
        var changing = changes.map(\.action)
        #if VPHONE_COMBINE
        if isReceiving { changing.append { [receivers] in receivers.deliver() } }
        if isGoingBack { covered = received.map(\.action) + covered }
        #endif
        acting = isGoingBack ? covered + acting + changing : changing + covered + acting
        #if VPHONE_EVENTUALLY
        if let animation = Motion.current?.leaving { gone.forEach { Animation.finish(animation, removed: true, $0) } } else { acting += gone }
        #else
        acting += gone
        #endif
        (shown, isGoingBack) = (appearing, false)
        for action in acting { action() }
        #if VPHONE_COMBINE
        if isReceiving { receivers.deliver() }
        #endif
        return acting.count > others
    }

    private static func isInside(_ places: Set<[Identity]>, _ view: Reporter) -> Bool { places.contains { view.place.starts(with: $0) } }

    /// Puts each view after the navigation screens that it holds, as iOS does when a tab or screen is hidden or comes back.
    private static func innerFirst(_ views: [Reporter]) -> [Reporter] {
        var result: [Reporter] = []
        for view in views { result.insert(view, at: result.firstIndex {
            view.place.starts(with: $0.place) && view.place[$0.place.count...].contains { if case .screen = $0 { true } else { false } }
        } ?? result.count) }
        return result
    }

    /// Later siblings report first, and a view after what it holds, unless that includes an `if` or a `ForEach`.
    func render(_ group: Group, onAppear appear: (() -> Void)? = nil, onDisappear disappear: (() -> Void)? = nil) -> [Node] {
        report { render(group) } as: { Report(appear: appear, disappear: disappear, isAppearance: true) }
    }

    /// `first` puts the report before those of the content, so that it hears first that both are gone.
    func report(first: Bool = false, _ content: () -> [Node], as report: () -> Report) -> [Node] {
        path.append(.appear)
        defer { path.removeLast() }
        let (start, before) = (reports.appearing.count, choices)
        var nodes = content()
        for index in nodes.indices { nodes[index].appears = AppearMark(path, nodes[index].appears) }
        let report = report()
        if report.outerFirst, !report.appearsInOrder {
            // As on Apple, `onPreferenceChange` lets the actions around its view go before those of the views inside.
            let inside = reports.appearing[start...]
            let own = inside.filter { Reporter.isAround(path, $0.place) }
            if own.count < inside.count {
                reports.appearing.replaceSubrange(start..., with: inside.filter { !Reporter.isAround(path, $0.place) } + own)
                choices += 1
            }
        }
        var index = first || choices == before ? start : reports.appearing.count
        if index > start, !report.outerFirst {
            // The same view's inner modifiers go first.
            while index > start, reports.appearing[index - 1].place.starts(with: path),
                  reports.appearing[index - 1].place.dropFirst(path.count).allSatisfy(\.isModifier) { index -= 1 }
        }
        reports.appearing.insert(Reporter(place: path, report: report), at: index)
        return nodes
    }

    /// Builds a screen of its own. Returns the screens that it shows over itself.
    func separately(_ slot: PresentationSlot, _ id: AnyHashable, _ content: () -> Void) -> [Node] {
        let (outer, start) = ((level, screen, reports.preferences, hasBars, tabs, tag, namesRows, windows), reports.end)
        (level, screen, reports.preferences, hasBars, tabs, tag, namesRows, windows) = (slot, nil, PreferenceValues(), false, nil, nil, false, false)
        path.append(.presented(id))
        let list = section
        section = nil
        defer {
            section = list
            path.removeLast()
            (level, screen, reports.preferences, hasBars, tabs, tag, namesRows, windows) = outer
        }
        content()
        return reports.removePresented(since: start)
    }

    /// Builds views that keep their state but are not on show unless `isShown` says so afterwards. `hasAppeared` can
    /// differ from that while a page turns.
    func hiding(unless isShown: () -> Bool, hasAppeared: (() -> Bool)? = nil, _ content: () -> [Node]) -> [Node] {
        let (start, preferences) = (reports.end, reports.preferences)
        let nodes = content()
        let isShown = isShown()
        if hasAppeared == nil {
            keeps(path, isShown: isShown)
        }
        if !(hasAppeared?() ?? isShown) { reports.removeAppearing(since: start) }
        if isShown { return nodes }
        _ = reports.removePresented(since: start)
        reports.bars.removeSubrange(start.bars...)
        reports.preferences = preferences
        return []
    }

    /// Notes whether a tab or navigation screen that is built is also on show.
    func keeps(_ place: [Identity], isShown: Bool) {
        if !isShown { hiddenPlaces.insert(place) } else if hiddenPlaces.remove(place) != nil { returnedPlaces.insert(place) }
    }
    func forgets(_ place: [Identity]) { hiddenPlaces.remove(place) }

    func with(_ environment: EnvironmentValues, _ content: () -> [Node]) -> [Node] {
        let outer = self.environment
        self.environment = environment
        defer { self.environment = outer }
        return content()
    }

    func render(_ group: Group, id: some Hashable) -> [Node] {
        var nodes = render(group, at: .id(AnyHashable(id)))
        for index in nodes.indices { nodes[index].cell = Cell(AnyHashable(id), of: nil, in: nodes[index].cell) }
        return nodes
    }

    /// Light or dark for every view that does not choose for itself.
    func use(_ scheme: ColorScheme) {
        if environment.colorScheme != scheme { pass { $0.colorScheme = scheme } }
    }

    /// Changes what every view on screen finds in the environment.
    func pass(_ change: (inout EnvironmentValues) -> Void) {
        change(&environment)
        root?.mark(.result)
    }

    func render(beside group: Group) -> [Node] { render(group, at: .beside) }

    #if VPHONE_EVENTUALLY
    var shownNodes: [Node] { screenNodes }

    /// Builds a screen in the middle of an action, for changes with an animation of their own. What appears is told later.
    func rebuild(looking: Bool = true) {
        if looking { mark() }
        if root.isMarked { build() }
    }
    #endif

    /// Rows that come into view belong to the same change as the build that moved them there.
    private func build() {
        func settled() {
            construct()
            settleRows()
        }
        #if VPHONE_EVENTUALLY
        if let motion = Motion.current { return motion.around(self, settled) }
        #endif
        settled()
    }

    private func construct() {
        Host.buildingBody = true
        defer { Host.buildingBody = false }
        place(root)
        if let settleScheme, settleScheme(self) { place(root) }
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
        record.take(environment, in: self)
        // A view between a `TabView` and its tabs, or a `Picker` and its options, takes part in what they build.
        if tabs != nil || namesRows { record.resultChanged = true }
        #if VPHONE_HOT
        // A patch never changes the app's own body. Running it again could make a new model for the first view.
        if isRedrawing, record === root { record.resultChanged = true } else if rebuildsAll { record.bodyChanged = true }
        #else
        if rebuildsAll { record.bodyChanged = true }
        #endif
        let waits = record.isNew && record.waitsFor?.mark.isReady == false
        if waits { record.waitsFor?.held() }
        guard record.isMarked, !waits else {
            reports.append(record.reports)
            choices += record.choices
            return
        }
        let (start, before, others) = (reports.end, choices, reports.preferences)
        reports.preferences = PreferenceValues()
        record.update(in: self) { result in
            let nodes = render(result)
            return record === root ? Presentation.stack(docked(nodes, since: start), reports.presented) : nodes
        }
        record.reports = reports.added(since: start)
        (record.reports.preferences, reports.preferences) = (reports.preferences, others)
        reports.preferences.add(record.reports.preferences)
        record.choices = choices - before
    }

    func render(_ group: Group, at identity: Identity? = nil) -> [Node] {
        switch identity {
        case .branch, .item: choices += 1
        default: break
        }
        switch group.content {
        case .ready(let nodes):
            #if VPHONE_EVENTUALLY
            if let motion = Motion.current, let identity, identity.isChosen {
                var nodes = nodes
                motion.stamp(&nodes, at: path + [identity])
                return nodes
            }
            #endif
            return nodes
        case .deferred(let build):
            guard let identity else { return build(self) }
            path.append(identity)
            defer { path.removeLast() }
            #if VPHONE_EVENTUALLY
            if let motion = Motion.current, identity.isChosen {
                var nodes = build(self)
                motion.stamp(&nodes, at: path)
                return nodes
            }
            #endif
            return build(self)
        }
    }

    /// Renders the group at its own place and keeps the object that belongs there while the view stays.
    func keep<T: AnyObject>(beside group: Group, _ update: (T?) -> T) -> [Node] { keep(update) { _ in render(group) } }

    func keep<T: AnyObject>(_ update: (T?) -> T, _ content: (T) -> [Node]) -> [Node] {
        path.append(.receiver)
        defer { path.removeLast() }
        guard let record = Reading.record else { return content(update(nil)) }
        let key = Array(path[record.depth...])
        let object = update(record.keptBefore[key] as? T)
        record.kept[key] = object
        return content(object)
    }

    /// How far the list or scroll view at this place is scrolled. Unlike `keep`, it gives the views inside no other identity.
    func scrollSpot() -> ScrollSpot {
        guard let record = Reading.record else { return ScrollSpot() }
        var key = Array(path[record.depth...]) + [.receiver]
        while record.kept[key] != nil { key.append(.receiver) }
        let spot = record.keptBefore[key] as? ScrollSpot ?? ScrollSpot()
        record.kept[key] = spot
        return spot
    }

    func watch(_ object: some ObservableObject) -> Watch { Watch(object, for: Reading.record!.watcher) }

    /// Builds the view only once `mark` is ready, and calls `held` until then. Meanwhile its last nodes stay.
    func child<V: View>(_ view: V, after mark: PlaceMark? = nil, held: (() -> Void)? = nil) -> [Node] {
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
        if let mark, let held {
            record.waitsFor = (mark, held)
            mark.waiting = record
        }
        place(record)
        return record.nodes
    }
}
