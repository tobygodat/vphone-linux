#if VPHONE_EVENTUALLY
import FoundationEssentials
import func Glibc.getenv

/// Where the transactions of `.animation` and `.transaction` around a node begin, counted in its steps.
struct Scope {
    let step: Int
    /// The build that this belongs to, or nil if it always counts.
    let build: Int?
    let animation: Animation?
}

/// The looks of a transition, as motion.py reads them.
final class Transit {
    let arrival: [String], departure: [String]
    let arrivalAnimation: Animation?, departureAnimation: Animation?
    init(arrival: [String], departure: [String], arrivalAnimation: Animation?, departureAnimation: Animation?) {
        (self.arrival, self.departure) = (arrival, departure)
        (self.arrivalAnimation, self.departureAnimation) = (arrivalAnimation, departureAnimation)
    }
}

/// Moments between two screens, for checks that ask for them with `pump`. A virtual clock stands still until a check
/// moves it. Each build that animates something keeps the screen before it and the one after it. motion.py lays out both
/// and draws every view as far between them as its animation is.
@MainActor final class Motion {
    /// Nil unless a check pumps, so that other runs do none of this.
    static var current: Motion?
    /// The transaction of the code that is running now.
    nonisolated(unsafe) static var given: Transaction?
    /// Seconds since the app started.
    nonisolated(unsafe) static var clock = 0.0
    /// When views want to be built again because time went by. See `Alarm`.
    static var alarms: [ObjectIdentifier: Double] = [:]
    /// How long the phases that never end take to go around.
    static var rounds: [ObjectIdentifier: Double] = [:]

    private struct Update {
        let before: String
        let after: String
        let build: Int
        let start: Double
        let animations: [Animation]
        let outside: Int?
    }

    private(set) var holds = false
    private var pending: Transaction?
    private var isBuilding = false
    private var transaction = Transaction()
    private var build = 0
    private var animations: [Animation] = []
    private var updates: [Update] = []
    private var places: [[Identity]: Int] = [:]
    private var hasScreen = false
    private weak var tree: ViewTree?
    fileprivate var movers: [ObjectIdentifier: Mover] = [:]

    init(_ tree: ViewTree) { self.tree = tree }

    // MARK: Digits that roll

    /// Digits take as long as they were recorded to, whatever the animation of their change. motion.py moves them.
    private static let rollTime = Animation.linear(duration: 0.9)
    /// The texts in one screen whose digits roll.
    private var rolling: [String] = []

    /// The innermost transition counts for a text.
    static func roll(_ group: Group, _ roll: String) -> Group {
        func mark(_ nodes: inout [Node]) {
            for i in nodes.indices {
                if nodes[i].kind == "text", nodes[i].roll == nil { nodes[i].roll = roll }
                if var children = nodes[i].children {
                    mark(&children)
                    nodes[i].children = children
                }
            }
        }
        return Group { tree in
            var nodes = tree.render(group)
            mark(&nodes)
            return nodes
        }
    }

    // MARK: Which animation a change has

    /// Call this before a value changes. Changes with different transactions are built one after the other, as on Apple.
    nonisolated static func willChange() {
        guard MainThread.isCurrent else { return }
        MainActor.assumeIsolated { current?.note() }
    }

    private func note() {
        guard !Host.buildingBody else { return }
        let given = Self.given ?? Transaction()
        if let pending, pending.animation != given.animation || pending.disablesAnimations != given.disablesAnimations {
            tree?.rebuild()
        }
        pending = given
    }

    private func index(_ animation: Animation?) -> Int? {
        guard let animation else { return nil }
        if let known = animations.firstIndex(of: animation) { return known }
        animations.append(animation)
        return animations.count - 1
    }

    /// What views on their way out wait for before they report that they are gone.
    var leaving: Animation? { holds ? transaction.animation : nil }

    /// Builds one screen and keeps what it animates.
    func around(_ tree: ViewTree, _ construct: () -> Void) {
        build += 1
        (animations, transaction, pending) = ([], pending ?? Transaction(), nil)
        rolling = []
        let before = hasScreen ? json(tree.shownNodes, .before) : ""
        let rolled = rolling
        rolling = []
        let outside = index(transaction.animation)
        construct()
        defer { hasScreen = true }
        guard hasScreen, !animations.isEmpty else { return }
        let after = json(tree.shownNodes, .after)
        guard before != after else { return }
        if rolling != rolled { _ = index(Self.rollTime) }
        if updates.count == 32 { updates.remove(at: updates.firstIndex(where: isOver) ?? 0) }
        updates.append(Update(before: before, after: after, build: build, start: Self.clock, animations: animations, outside: outside))
    }

    func scope(_ group: Group, _ change: @escaping (inout Transaction) -> Void) -> Group {
        Group { tree in self.apply(change, always: true) { tree.render(group) } }
    }

    /// The change applies to what a modifier adds. The view it modifies keeps the transaction from outside.
    func scope(_ modifier: some ViewModifier, on content: Group, _ change: @escaping (inout Transaction) -> Void) -> Group {
        Group { tree in
            let outer = self.transaction
            return tree.render(self.scope(modifier._apply(to: self.scope(content) { $0 = outer }), change))
        }
    }

    private final class Last<Value> {
        let value: Value
        init(_ value: Value) { self.value = value }
    }

    /// The change counts only for builds in which the value is another one.
    func scope<Value: Equatable>(_ group: Group, when value: Value, _ change: @escaping (inout Transaction) -> Void) -> Group {
        Group { tree in
            var isNew = false
            return tree.keep { (last: Last<Value>?) in
                isNew = last.map { $0.value != value } ?? false
                return isNew || last == nil ? Last(value) : last!
            } _: { _ in
                isNew ? self.apply(change, always: false) { tree.render(group) } : tree.render(group)
            }
        }
    }

    private func apply(_ change: (inout Transaction) -> Void, always: Bool, _ content: () -> [Node]) -> [Node] {
        let outer = transaction
        change(&transaction)
        let animation = transaction.animation
        _ = index(animation)
        var nodes = content()
        transaction = outer
        for i in nodes.indices { nodes[i].scopes.append(Scope(step: nodes[i].steps.count, build: always ? nil : build, animation: animation)) }
        return nodes
    }

    /// Gives views from an `if`, a `ForEach` or an `id` a number that stays theirs, to tell the ones that come and go.
    func stamp(_ nodes: inout [Node], at place: [Identity]) {
        guard nodes.contains(where: { $0.place == nil }) else { return }
        let number = places[place] ?? places.count
        places[place] = number
        for i in nodes.indices where nodes[i].place == nil { nodes[i].place = [number, i] }
    }

    // MARK: Numbers of the app's own that move

    func retarget<V>(_ mover: inout Mover?, from old: V, to new: V, for record: Record) {
        guard let animation = transaction.animation, let old = old as? any Animatable, let new = new as? any Animatable else { return }
        func open<A: Animatable>(_ old: A) {
            guard let new = new as? A, !(A.AnimatableData.self == EmptyAnimatableData.self) else { return }
            let way = new.animatableData - old.animatableData
            guard way != .zero else { return }
            let runs = mover as? Runs<A.AnimatableData> ?? Runs(record)
            runs.add(way, animation)
            mover = runs
            movers[ObjectIdentifier(runs)] = runs
        }
        open(old)
    }

    func play(_ mover: Mover) { movers[ObjectIdentifier(mover)] = mover }
    func drop(_ mover: Mover) { movers[ObjectIdentifier(mover)] = nil }

    // MARK: The clock

    /// Leaves the animations of the next change unfinished, for a `pump` that follows.
    func hold(_ flag: Bool) {
        guard flag != holds else { return }
        holds = flag
        guard !movers.isEmpty else { return }
        for mover in movers.values { mover.move() }
        tree?.rebuild()
    }

    /// Moves the clock to the end of every animation that has one. The others go on, and only show once a check pumps.
    func finish() {
        let ends = updates.map { ($0.start, $0.animations) } + movers.values.flatMap(\.running)
        for (start, animations) in ends {
            for length in animations.map(\.curve.length) where length.isFinite { Self.clock = max(Self.clock, start + length) }
        }
        advance()
    }

    /// Moves the clock, and stops on the way for each completion.
    func pump(_ milliseconds: Double, _ settle: () -> [Node]) -> [Node] {
        let end = Self.clock + milliseconds / 1000
        var stuck = 0
        while Host.unsupported == nil, stuck < 1000 {
            guard let next = [AnimationEnds.next(until: end), Self.alarms.values.min()].compactMap(\.self).min(), next <= end else { break }
            stuck = next > Self.clock ? 0 : stuck + 1
            Self.clock = max(Self.clock, next)
            advance()
            _ = settle()
            AnimationEnds.run(until: Self.clock)
            _ = settle()
        }
        Self.clock = end
        advance()
        return settle()
    }

    private func advance() {
        // A change that is over still hides those before it, because it started from where they were.
        // A spring takes the speed of earlier ones with it, so those stay as long as it moves.
        if !updates.contains(where: { !isOver($0) && $0.animations.contains { $0.curve.merging != nil } }) {
            updates = Array(updates.drop(while: isOver))
        }
        guard !movers.isEmpty else { return }
        for (key, mover) in movers {
            mover.move()
            if mover.isDone || mover.record == nil { movers[key] = nil }
        }
        // Numbers that move take no part in the animation of a change at the same time, such as the next phase.
        tree?.rebuild(looking: false)
    }

    private func isOver(_ update: Update) -> Bool {
        update.animations.allSatisfy { $0.curve.part(at: Self.clock - update.start) == nil }
    }

    // MARK: The live preview

    /// The live preview shows each action's whole movement. It gets it at once, and the app is then already at the end.
    static let films = getenv("VPHONE_FILM") != nil
    /// With `VPHONE_FILM=ask`, for the grid, only the steps sent as `["film", ...]` are filmed. The others go straight to the end.
    static let asks = getenv("VPHONE_FILM").map { String(cString: $0) } == "ask"
    static var filming = !asks

    /// Plays every animation to its end, 60 times a second, and returns what motion.py needs to draw that. At most 4 seconds
    /// are filmed. What never ends is filmed for one round more, from which the preview goes on by itself. A timeline that
    /// builds the same screen 30 times in a row and for more than a second has nothing to show. One that shows whole seconds does.
    func film(_ nodes: [Node], _ settle: () -> [Node]) -> String? {
        var isTicking: Bool { Self.alarms.values.contains { $0 <= Self.clock + 1 } }
        guard holds, !(updates.isEmpty && movers.isEmpty) || isTicking else { return nil }
        var changes: [Int: Int] = [:], list: [String] = [], shots: [String] = [], last = "", loop: Int?, end = 240
        var ticks = 0, still = 0, changed = Self.clock
        func shoot(_ nodes: [Node]) {
            let now = json(nodes, .now)
            let parts = updates.map { update in
                if changes[update.build] == nil {
                    changes[update.build] = list.count
                    list.append(heading(update) + "}")
                }
                return "[\(changes[update.build]!),[" + self.parts(of: update) + "],\(Self.clock - update.start)]"
            }
            still = now == last ? still + 1 : 0
            shots.append("{\"now\":\(now == last ? "null" : now),\"updates\":[\(parts.joined(separator: ","))]}")
            last = now
        }
        shoot(nodes)
        while shots.count < end {
            let running = updates.map { ($0.start, $0.animations) } + movers.values.flatMap(\.running)
            if running.isEmpty && AnimationEnds.isEmpty {
                if !isTicking { break }
                if ticks >= 30, Self.clock - changed > 1.1 {
                    shots.removeLast(still)
                    loop = nil
                    break
                }
                if loop == nil { (loop, end) = (shots.count - 1, shots.count + 240) }
            }
            if loop == nil, AnimationEnds.isEmpty, let round = Self.rounds.values.max(), Double(shots.count) >= round * 60 {
                (loop, end) = (shots.count - 1, min(480, shots.count + Int((round * 60).rounded())))
            }
            if loop == nil, Self.rounds.isEmpty, AnimationEnds.isEmpty, let round = commonRound(running) {
                loop = shots.count - 1
                end = min(480, shots.count + Int((round * 60).rounded()))
                if shots.count >= end { break }
            }
            let due = Self.alarms.values.min() ?? .infinity
            shoot(pump(1000.0 / 60, settle))
            if !running.isEmpty { still = 0 }
            if still == 0 {
                (ticks, changed) = (0, Self.clock)
            } else if due <= Self.clock {
                ticks += 1
            }
        }
        if shots.count == 1, list.isEmpty { return nil }
        return "{\"changes\":[\(list.joined(separator: ","))],\"shots\":[\(shots.joined(separator: ","))],\"loop\":\(loop.map(String.init) ?? "null")}"
    }

    /// The longest round, once nothing but rounds is left.
    private func commonRound(_ running: [(Double, [Animation])]) -> Double? {
        var longest: Double?
        for (start, animations) in running {
            for animation in animations where animation.curve.part(at: Self.clock - start) != nil {
                guard let round = animation.curve.round, Self.clock >= start + round.start else { return nil }
                longest = max(longest ?? 0, round.length)
            }
        }
        return longest
    }

    // MARK: The trace

    private enum Side { case before, after, now }

    private func json(_ nodes: [Node], _ side: Side) -> String {
        Self.detail = { node in MainActor.assumeIsolated { self.detail(of: node, side) } }
        defer { Self.detail = nil }
        return Node.text(of: nodes)
    }
    /// Set while the screens for motion.py are written, which say more than those of the trace.
    nonisolated(unsafe) static var detail: ((Node) -> String)?

    private func parts(of update: Update, at time: Double = Motion.clock) -> String {
        update.animations.map { "\($0.curve.part(at: time - update.start) ?? 1)" }.joined(separator: ",")
    }

    /// What stays the same about a change, without the closing brace.
    private func heading(_ update: Update) -> String {
        let springs = update.animations.map { animation in
            animation.curve.merging.map { "[\($0.stiffness / $0.mass),\($0.damping / $0.mass)]" } ?? "null"
        }.joined(separator: ",")
        // A spring stops the other animations where they are when it starts.
        let hasSpring = update.animations.contains { $0.curve.merging != nil }
        let earlier = updates.prefix { hasSpring && $0.build < update.build }.map { "[\($0.build),[\(parts(of: $0, at: update.start))]]" }.joined(separator: ",")
        return "{\"build\":\(update.build),\"earlier\":[\(earlier)],\"springs\":[\(springs)],\"outside\":\(update.outside.map(String.init) ?? "null"),"
            + "\"before\":\(update.before),\"after\":\(update.after)"
    }

    /// What motion.py needs to draw this moment, or nil if nothing moves.
    func moment(_ nodes: [Node]) -> String? {
        guard holds, !updates.isEmpty else { return nil }
        let list = updates.map { update in
            heading(update) + ",\"parts\":[\(parts(of: update))],\"time\":\(Self.clock - update.start)}"
        }
        return "{\"now\":\(json(nodes, .now)),\"updates\":[\(list.joined(separator: ","))]}"
    }

    /// Only the new screen says which animations apply. A view that was not built again still has those of an earlier change.
    private func detail(of node: Node, _ side: Side) -> String {
        var text = ""
        if let place = node.place { text += ",\"id\":[\(place[0]),\(place[1])]" }
        let scopes = side == .after ? node.scopes.filter { $0.build == nil || $0.build == build } : []
        if !scopes.isEmpty {
            text += ",\"scopes\":[" + scopes.map { scope in
                "[\(scope.step),\(scope.build.map(String.init) ?? "null"),\(index(scope.animation).map(String.init) ?? "null")]"
            }.joined(separator: ",") + "]"
        }
        if let roll = node.roll, !roll.isEmpty {
            rolling.append(node.title ?? "")
            text += ",\"roll\":" + roll
        }
        if side != .now, let transit = node.transit {
            func looks(_ looks: [String]) -> String { "[" + looks.joined(separator: ",") + "]" }
            func number(_ animation: Animation?) -> String { index(animation).map(String.init) ?? "null" }
            text += ",\"transit\":[\(looks(transit.arrival)),\(looks(transit.departure)),"
                + "\(number(transit.arrivalAnimation)),\(number(transit.departureAnimation))]"
        }
        return text
    }
}

/// The unfinished animations of one view's own numbers.
@MainActor class Mover {
    fileprivate private(set) weak var record: Record?
    init(_ record: Record) { self.record = record }
    var isDone: Bool { true }
    fileprivate func move() { record?.mark(.body) }
    var running: [(Double, [Animation])] { [] }
    /// The view with the numbers that it has now.
    func moved<V>(_ view: V) -> V { view }
}

private final class Runs<Data: VectorArithmetic>: Mover {
    private var runs: [(way: Data, animation: Animation, start: Double)] = []

    func add(_ way: Data, _ animation: Animation) { runs.append((way, animation, Motion.clock)) }
    override var isDone: Bool { runs.isEmpty }
    override func move() {
        super.move()
        func isOver(_ animation: Animation, _ start: Double) -> Bool { animation.curve.part(at: Motion.clock - start) == nil }
        if !runs.contains(where: { $0.animation.curve.merging != nil && !isOver($0.animation, $0.start) }) {
            runs = Array(runs.drop { isOver($0.animation, $0.start) })
        }
    }
    override var running: [(Double, [Animation])] { runs.map { ($0.start, [$0.animation]) } }
    override func moved<V>(_ view: V) -> V {
        guard Motion.current?.holds == true, !runs.isEmpty, let animatable = view as? any Animatable else { return view }
        func open<A: Animatable>(_ view: A) -> Any {
            var (view, data) = (view, view.animatableData as! Data)
            var rest = Data.zero, scale = 1.0, clock = Motion.clock, i = runs.count - 1
            while i >= 0 {
                let part = runs[i].animation.curve.part(at: clock - runs[i].start)
                guard runs[i].animation.curve.merging != nil else {
                    scale *= 1 - (part ?? 1)
                    rest += runs[i].way.scaled(by: scale)
                    i -= 1
                    continue
                }
                var chain: [(spring: Spring, time: Double)] = [], left = 0.0
                while i >= 0, let spring = runs[i].animation.curve.merging {
                    chain.insert((spring, clock - runs[i].start), at: 0)
                    left = part == nil ? 0 : chain.count == 1 ? 1 - part! : Curve.left(through: chain)
                    rest += runs[i].way.scaled(by: scale * left)
                    i -= 1
                }
                // The spring stopped what was not a spring where it was.
                scale *= left
                clock = runs[i + 1].start
            }
            data -= rest
            view.animatableData = data as! A.AnimatableData
            return view
        }
        return open(animatable) as! V
    }
}

extension Modified: @preconcurrency Animatable where Modifier: Animatable {
    var animatableData: Modifier.AnimatableData {
        get { modifier.animatableData }
        set { modifier.animatableData = newValue }
    }
}
#endif
