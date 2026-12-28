/// Something a finger does to a view: `["tap", name]`, `["taps", name, "2"]`, `["press", name, "0.8"]`, `["drag", name, "60 20"]`
/// or `["pinch", name, "1.5 45"]`.
/// Only apps with a gesture link this file. Drag.swift adds the gestures that want to know where the finger is.
struct Play {
    struct Touch {
        let down: Double
        var up: Double
        var cancelled = false
        /// Where the finger is from a time on, in points from where it came down.
        var moves: [(time: Double, x: Double, y: Double)] = []

        /// When the finger has left the circle around where it was, or when it lifts.
        func leaves(_ radius: Double, after start: Double) -> Double {
            let from = place(at: start)
            func distance(_ x: Double, _ y: Double) -> Double { ((x - from.x) * (x - from.x) + (y - from.y) * (y - from.y)).squareRoot() }
            return moves.first { $0.time > start && distance($0.x, $0.y) > radius }?.time ?? up
        }
        func place(at time: Double) -> (x: Double, y: Double) { moves.last { $0.time <= time }.map { ($0.x, $0.y) } ?? (0, 0) }
    }
    var touches: [Touch]
    /// Where the view with the gesture is. See Drag.swift.
    var spot: PlaceMark?
    var origin: (mark: TouchMark, x: Double, y: Double)?
    /// For two fingers around a point: from a time on, how far apart they are, as a part of the first distance, and how far
    /// they turned. Gestures of one finger don't hear them.
    var pair: [(time: Double, scale: Double, degrees: Double)]?

    /// The touch that a gesture hears if it starts now. It may have begun before, for the second part of a sequence.
    func touch(from start: Double) -> Touch? { touches.first { $0.up > start } }
}

enum MomentKind { case changed, ended, cancelled }

/// What one gesture makes of a play.
public struct _Moments<Value> {
    typealias Kind = MomentKind
    struct Moment {
        let time: Double, kind: Kind, value: Value?
        var actions: [() -> Void] = []
    }
    var moments: [Moment] = []
    /// When it was recognized, and when its touches were over. nil if it failed.
    var success: (at: Double, end: Double)?

    func map<New>(_ transform: (Value) -> New) -> _Moments<New> {
        _Moments<New>(moments: moments.map { moment in
            _Moments<New>.Moment(time: moment.time, kind: moment.kind, value: moment.value.map(transform), actions: moment.actions)
        }, success: success)
    }
    func adding(first: Bool, _ action: (Moment) -> (() -> Void)?) -> Self {
        var copy = self
        for index in moments.indices {
            guard let action = action(moments[index]) else { continue }
            copy.moments[index].actions.insert(action, at: first ? 0 : moments[index].actions.count)
        }
        return copy
    }
}

public struct _Recognizer<Value> {
    /// The steps that may set it off.
    var steps: [String]
    var waits: [Double] = []
    /// Finds out where the finger is in the view, for gestures that report it.
    var locate: ((Play, _ marked: TouchMark, _ target: String?, ViewTree) -> PlaceMark?)?
    let recognize: (_ play: Play, _ start: Double) -> _Moments<Value>

    func with<New>(_ recognize: @escaping (Play, Double) -> _Moments<New>) -> _Recognizer<New> {
        _Recognizer<New>(steps: steps, waits: waits, locate: locate, recognize: recognize)
    }
    func with<Other, New>(_ other: _Recognizer<Other>, sequenced: Bool = false,
                          _ recognize: @escaping (Play, Double) -> _Moments<New>) -> _Recognizer<New> {
        let delay = sequenced ? waits.max() ?? 0 : 0
        return _Recognizer<New>(steps: steps + other.steps.filter { !steps.contains($0) }, waits: waits + other.waits.map { delay + $0 },
                                locate: locate ?? other.locate, recognize: recognize)
    }
    func adding(first: Bool = false, _ action: @escaping (_Moments<Value>.Moment) -> (() -> Void)?) -> Self {
        with { play, start in recognize(play, start).adding(first: first, action) }
    }
}

@preconcurrency @MainActor public protocol Gesture<Value> {
    associatedtype Value
    associatedtype Body: Gesture
    var body: Body { get }
    func _recognizer() -> _Recognizer<Value>
}
extension Gesture where Body.Value == Value {
    public func _recognizer() -> _Recognizer<Value> { body._recognizer() }
}
extension Gesture where Body == Never {
    public var body: Never { fatalError("This gesture has no body.") }
}
extension Never: Gesture {
    public typealias Value = Never
    public typealias Body = Never
    public var body: Never { fatalError("Never has no body.") }
    public func _recognizer() -> _Recognizer<Never> { _Recognizer(steps: []) { _, _ in _Moments() } }
}

public struct _ChangedGesture<Content: Gesture, Value>: Gesture {
    public typealias Body = Never
    let content: Content
    let change: @MainActor (_Recognizer<Content.Value>) -> _Recognizer<Value>
    public func _recognizer() -> _Recognizer<Value> { change(content._recognizer()) }
}

extension Gesture {
    private func adding(first: Bool = false, _ action: @escaping (_Moments<Value>.Moment) -> (() -> Void)?) -> _ChangedGesture<Self, Value> {
        _ChangedGesture(content: self) { $0.adding(first: first, action) }
    }

    public func onChanged(_ action: @escaping (Value) -> Void) -> _ChangedGesture<Self, Value> where Value: Equatable {
        adding { moment in moment.kind == .changed ? moment.value.map { value in { action(value) } } : nil }
    }

    public func onEnded(_ action: @escaping (Value) -> Void) -> _ChangedGesture<Self, Value> {
        adding { moment in moment.kind == .ended ? moment.value.map { value in { action(value) } } : nil }
    }

    public func map<New>(_ transform: @escaping (Value) -> New) -> _ChangedGesture<Self, New> {
        _ChangedGesture(content: self) { inner in inner.with { play, start in inner.recognize(play, start).map(transform) } }
    }

    /// Changes the state while the gesture goes on. `onChanged` reads the new value, and `onEnded` the first one again.
    public func updating<State>(
        _ state: GestureState<State>, body: @escaping (Value, inout State, inout Transaction) -> Void
    ) -> _ChangedGesture<Self, Value> {
        adding(first: true) { moment in
            guard moment.kind == .changed, let value = moment.value else { return { state.reset() } }
            return {
                var (new, transaction) = (state.wrappedValue, Transaction())
                body(value, &new, &transaction)
                state.set(new)
            }
        }
    }

    public func sequenced<Other: Gesture>(before other: Other) -> SequenceGesture<Self, Other> { SequenceGesture(self, other) }
    public func simultaneously<Other: Gesture>(with other: Other) -> SimultaneousGesture<Self, Other> { SimultaneousGesture(self, other) }
    public func exclusively<Other: Gesture>(before other: Other) -> ExclusiveGesture<Self, Other> { ExclusiveGesture(self, other) }
}

/// A finger may stay for 0.6 seconds but not for 1. The limit of 0.8 between them is a guess.
public struct TapGesture: Gesture {
    public typealias Body = Never
    public var count: Int
    public init(count: Int = 1) { self.count = count }

    public func _recognizer() -> _Recognizer<Void> {
        _Recognizer(steps: [count == 1 ? "tap" : "taps"]) { [count] play, start in
            guard count > 0, play.pair == nil else { return _Moments() }
            let touches = play.touches.filter { $0.down >= start }.prefix(count)
            guard touches.count == count, let end = touches.last?.up, touches.allSatisfy({ !$0.cancelled && $0.leaves(10, after: $0.down) == $0.up && $0.up - $0.down <= 0.8 }) else { return _Moments() }
            return _Moments(moments: [.init(time: end, kind: .ended, value: ())], success: (end, end))
        }
    }
}

public struct LongPressGesture: Gesture {
    public typealias Body = Never
    public var minimumDuration, maximumDistance: Double
    public init(minimumDuration: Double = 0.5, maximumDistance: Double = 10) {
        (self.minimumDuration, self.maximumDistance) = (minimumDuration, maximumDistance)
    }

    public func _recognizer() -> _Recognizer<Bool> {
        _Recognizer(steps: ["press"], waits: [minimumDuration]) { [self] play, start in
            guard play.pair == nil, let touch = play.touch(from: start) else { return _Moments() }
            let start = max(start, touch.down), end = touch.leaves(maximumDistance, after: start), due = start + minimumDuration
            let pressed = _Moments<Bool>.Moment(time: start, kind: .changed, value: true)
            guard touch.cancelled ? end > due : end - due > -0.0001 else {
                return _Moments(moments: [pressed, .init(time: end, kind: .cancelled, value: nil)])
            }
            return _Moments(moments: [pressed, .init(time: due, kind: .ended, value: true)], success: (due, due))
        }
    }
}

/// The second gesture starts once the first was recognized, also while the finger is still down.
public struct SequenceGesture<First: Gesture, Second: Gesture>: Gesture {
    public typealias Body = Never
    public enum Value { case first(First.Value), second(First.Value, Second.Value?) }
    public var first: First, second: Second
    public init(_ first: First, _ second: Second) { (self.first, self.second) = (first, second) }

    public func _recognizer() -> _Recognizer<Value> {
        let (first, second) = (first._recognizer(), second._recognizer())
        return first.with(second, sequenced: true) { play, start in
            let one = first.recognize(play, start)
            guard let success = one.success, let value = one.moments.last(where: { $0.kind == .ended })?.value else { return one.map { .first($0) } }
            var all = _Moments<Value>()
            all.moments = one.moments.map {
                .init(time: $0.time, kind: .changed, value: $0.kind == .ended ? .second(value, nil) : $0.value.map { .first($0) }, actions: $0.actions)
            }
            let two = second.recognize(play, success.end).map { Value.second(value, $0) }
            all.moments += two.moments
            all.success = two.success
            if two.success == nil, two.moments.last?.kind != .cancelled {
                all.moments.append(.init(time: play.touch(from: success.end)?.up ?? success.end, kind: .cancelled, value: nil))
            }
            return all
        }
    }
}
extension SequenceGesture.Value: Equatable where First.Value: Equatable, Second.Value: Equatable {}

public struct SimultaneousGesture<First: Gesture, Second: Gesture>: Gesture {
    public typealias Body = Never
    public struct Value { public var first: First.Value?, second: Second.Value? }
    public var first: First, second: Second
    public init(_ first: First, _ second: Second) { (self.first, self.second) = (first, second) }

    public func _recognizer() -> _Recognizer<Value> {
        let (first, second) = (first._recognizer(), second._recognizer())
        return first.with(second) { play, start in
            let one = first.recognize(play, start), two = second.recognize(play, start)
            typealias Moment = _Moments<Value>.Moment
            var value = Value()
            var steps: [(time: Double, kind: MomentKind, actions: [() -> Void], take: () -> Void)] = []
            var others = two.moments
            for moment in one.moments {
                // What both do at once is one moment, and the second one's own actions run first, as recorded in PinchTurns.
                let twin = others.firstIndex { $0.time == moment.time && $0.kind == moment.kind }.map { others.remove(at: $0) }
                steps.append((moment.time, moment.kind, (twin?.actions ?? []) + moment.actions, {
                    value.first = moment.value ?? value.first
                    value.second = twin?.value ?? value.second
                }))
            }
            for moment in others { steps.append((moment.time, moment.kind, moment.actions, { value.second = moment.value ?? value.second })) }
            func place(_ step: (offset: Int, element: (time: Double, kind: MomentKind, actions: [() -> Void], take: () -> Void))) -> (Double, Int, Int) {
                (step.element.time, step.element.kind == .changed ? 0 : 1, step.offset)
            }
            let sorted = steps.enumerated().sorted { place($0) < place($1) }.map(\.element)
            let ends = [one.success, two.success].compactMap { $0 }
            let isCancelled = (one.success == nil || one.moments.last?.kind == .cancelled) && (two.success == nil || two.moments.last?.kind == .cancelled)
            var all = _Moments<Value>()
            for (index, step) in sorted.enumerated() {
                step.take()
                let kind: MomentKind = index + 1 < sorted.count ? .changed : isCancelled ? .cancelled : .ended
                all.moments.append(Moment(time: step.time, kind: kind, value: value, actions: step.actions))
            }
            if let at = ends.map(\.at).min(), let end = ends.map(\.end).max() { all.success = (at, end) }
            return all
        }
    }
}
extension SimultaneousGesture.Value: Equatable where First.Value: Equatable, Second.Value: Equatable {}

public struct ExclusiveGesture<First: Gesture, Second: Gesture>: Gesture {
    public typealias Body = Never
    public enum Value { case first(First.Value), second(Second.Value) }
    public var first: First, second: Second
    public init(_ first: First, _ second: Second) { (self.first, self.second) = (first, second) }

    public func _recognizer() -> _Recognizer<Value> {
        let (first, second) = (first._recognizer(), second._recognizer())
        return first.with(second) { play, start in
            let one = first.recognize(play, start)
            return one.success == nil ? second.recognize(play, start).map { .second($0) } : one.map { .first($0) }
        }
    }
}
extension ExclusiveGesture.Value: Equatable where First.Value: Equatable, Second.Value: Equatable {}

/// State that lasts as long as a gesture.
@preconcurrency @MainActor @propertyWrapper public final class GestureState<Value>: StateProperty, Comparing {
    private let state: State<Value>
    private let first: Value
    private let onReset: (Value, inout Transaction) -> Void

    public init(wrappedValue: Value, reset: @escaping (Value, inout Transaction) -> Void) {
        (state, first, onReset) = (State(wrappedValue: wrappedValue), wrappedValue, reset)
    }
    public convenience init(wrappedValue: Value) { self.init(wrappedValue: wrappedValue) { _, _ in } }
    public convenience init(initialValue: Value) { self.init(wrappedValue: initialValue) }
    public convenience init(wrappedValue: Value, resetTransaction: Transaction) { self.init(wrappedValue: wrappedValue) }
    public convenience init(initialValue: Value, resetTransaction: Transaction) { self.init(wrappedValue: initialValue) }
    public convenience init(initialValue: Value, reset: @escaping (Value, inout Transaction) -> Void) { self.init(wrappedValue: initialValue, reset: reset) }

    public var wrappedValue: Value { state.wrappedValue }
    public var projectedValue: GestureState { self }

    func isSame(as other: GestureState) -> Bool { state.isSame(as: other.state) }
    func fresh() -> GestureState { GestureState(wrappedValue: first, reset: onReset) }
    var isTaken: Bool { state.isTaken }
    func attach(to previous: AnyObject?, in tree: ViewTree) -> AnyObject { state.attach(to: previous, in: tree) }

    fileprivate func set(_ value: Value) { state.wrappedValue = value }
    fileprivate func reset() {
        var transaction = Transaction()
        onReset(state.wrappedValue, &transaction)
        set(first)
    }
}
extension GestureState where Value: ExpressibleByNilLiteral {
    public convenience init(resetTransaction: Transaction = Transaction()) { self.init(wrappedValue: nil) }
}

public struct GestureMask: OptionSet, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let none: Self = []
    public static let gesture = Self(rawValue: 1)
    public static let subviews = Self(rawValue: 2)
    public static let all: Self = [.gesture, .subviews]
}

/// A gesture on a view, or a view that takes no touches.
final class TouchMark: PlaceMark {
    enum Rank { case high, normal, simultaneous, blocks }
    struct Outcome {
        var moments: [(time: Double, actions: [() -> Void])]
        var success: (at: Double, end: Double)?
        var isLong = false
        /// How many taps it takes, if it is a tap.
        var taps = 0
    }
    nonisolated let rank: Rank
    private nonisolated let steps: [String]
    /// Whether nothing around the view is disabled. What is disabled inside does not matter.
    nonisolated let isEnabled: Bool
    let waits: [Double]
    /// Whether nothing inside of the view hears the touch.
    let coversInside: Bool
    private let recognize: (Play, Double) -> Outcome
    private let locate: ((Play, String?, ViewTree) -> PlaceMark?)?

    init<Value>(_ rank: Rank, _ recognizer: _Recognizer<Value>, isEnabled: Bool, coversInside: Bool = false) {
        (self.rank, steps, self.isEnabled, self.coversInside) = (rank, recognizer.steps, isEnabled, coversInside)
        waits = recognizer.waits
        recognize = { play, start in
            let found = recognizer.recognize(play, start)
            return Outcome(moments: found.moments.map { ($0.time, $0.actions) }, success: found.success, isLong: recognizer.steps == ["press"],
                           taps: recognizer.steps == ["tap"] ? 1 : recognizer.steps == ["taps"] ? 2 : 0)
        }
        var marked: () -> TouchMark? = { nil }
        locate = recognizer.locate.map { locate in { play, target, tree in marked().flatMap { locate(play, $0, target, tree) } } }
        super.init()
        marked = { [weak self] in self }
    }

    override nonisolated var touches: [String]? {
        if rank == .blocks { return [] }
        return isEnabled && !steps.isEmpty ? steps : nil
    }

    /// The gesture, once it knows where the view is.
    func ready(_ play: Play, _ target: String?, in tree: ViewTree) -> (Play, Double) -> Outcome {
        guard let locate, let spot = locate(play, target, tree) else { return recognize }
        return { [recognize] play, start in
            var play = play
            play.spot = spot
            return recognize(play, start)
        }
    }
}

@MainActor final class Toucher: Touching {
    var pointer: Pointer?
    typealias Listener = (rank: TouchMark.Rank, hears: (Play, Double) -> TouchMark.Outcome)
    struct Target {
        let node: Node
        let name: String?
    }

    /// The views that a name can mean: the texts and controls that hear a touch, then containers with that identifier or
    /// label, and gestures without any text by their number.
    private func targets(_ name: String, in tree: [Node]) -> [Target] {
        let leaves = tree.flatMap { $0.leaves() }.filter { $0.tap != nil || $0.marks.contains { $0.rank != .blocks } }
        let named = leaves.filter { $0.identifier == name || $0.label == name || $0.title == name }
        if !named.isEmpty {
            let active = named.filter { !$0.marks.contains { $0.rank == .blocks } }
            return (active.isEmpty ? named : active).map { Target(node: $0, name: name) }
        }
        var groups: [Node] = []
        /// The gesture may also be inside the named view, as it is for a chart.
        func look(_ nodes: [Node], _ outer: [LayoutStep], _ isInside: Bool) {
            for var node in nodes where node.children != nil && !node.isHidden {
                node.steps += outer
                let isNamed = isInside || node.identifier == name || node.label == name
                if isNamed, !node.marks.isEmpty { groups.append(node) }
                look(node.children!, node.steps.filter(\.isPlace), isNamed && node.marks.isEmpty)
            }
        }
        look(tree, [], false)
        if !groups.isEmpty { return groups.map { Target(node: $0, name: name) } }
        guard name.hasPrefix("Gesture "), let number = Int(name.dropFirst(8)), number > 0 else { return [] }
        var known = Set(leaves.filter { $0.title != nil || $0.label != nil || $0.identifier != nil }.flatMap { $0.marks.map { ObjectIdentifier($0) } })
        let unnamed = leaves.filter { leaf in leaf.marks.first.map { known.insert(ObjectIdentifier($0)).inserted } ?? false }
        return number <= unnamed.count ? [Target(node: unnamed[number - 1], name: nil)] : []
    }

    private func play(_ step: [String]) -> (play: Play?, failure: String?) {
        switch step[0] {
        case "tap": return (Play(touches: [.init(down: 0, up: 0.05)]), nil)
        case "taps":
            guard let count = Int(step[2]), 1...100 ~= count else { return (nil, "taps takes how often, from 1 to 100, not \(step[2].debugDescription)") }
            return (Play(touches: (0..<count).map { .init(down: Double($0) * 0.15, up: Double($0) * 0.15 + 0.05) }), nil)
        case "press":
            guard let seconds = Double(step[2]), seconds >= 0, seconds <= 3600 else { return (nil, "press takes a number of seconds, not \(step[2].debugDescription)") }
            return (Play(touches: [.init(down: 0, up: max(0.001, seconds))]), nil)
        case "pinch", "rotate":
            let numbers = step[2].split(separator: " ", omittingEmptySubsequences: false).map { Double($0) ?? .nan }
            let (scale, degrees) = step[0] == "rotate" ? (1, numbers[0]) : (numbers[0], numbers.count == 2 ? numbers[1] : 0)
            guard numbers.count == 1 || step[0] == "pinch" && numbers.count == 2, Self.isPair(scale, degrees) else {
                return (nil, "\(step[0]) takes \(step[0] == "pinch" ? "a scale, such as \"1.5\", or a scale and degrees, such as \"1.5 45\"" : "degrees, such as \"45\""), not \(step[2].debugDescription)")
            }
            return (Play(touches: [.init(down: 0, up: 0.25)], pair: (1...9).map { index in
                let part = Double(index) / 9
                return (time: Double(index) * 0.02, scale: 1 + (scale - 1) * part, degrees: degrees * part)
            }), nil)
        default:
            let numbers = step[2].split(separator: " ", omittingEmptySubsequences: false).map { Double($0) ?? .nan }
            guard 2...3 ~= numbers.count, numbers.allSatisfy({ abs($0) <= 100_000 }), numbers.count == 2 || numbers[2] >= 0 else {
                return (nil, "drag takes how far to the right and down, such as \"60 20\", or \"60 20 0.5\" to hold half a second first, not \(step[2].debugDescription)")
            }
            let (x, y, wait) = (numbers[0], numbers[1], numbers.count == 3 ? numbers[2] : 0)
            let moves = (1...9).map { index in
                let step = Double(index)
                return (time: wait + step * 0.02, x: x * step / 9, y: y * step / 9)
            }
            return (Play(touches: [.init(down: 0, up: wait + 0.25, moves: moves)]), nil)
        }
    }

    func perform(_ step: [String], in tree: [Node], on root: ViewTree) -> String?? {
        if step[0] == "pointer" { return .some(update(step, in: tree, on: root)) }
        if step[0] == "spread" { return .some(spread(step, in: tree, on: root)) }
        if step[0] == "touch" { return .some(touch(step, on: root)) }
        let found = targets(step[1], in: tree)
        if step[0] == "tap", found.allSatisfy({ $0.node.marks.isEmpty }) { return nil }
        #if VPHONE_EVENTUALLY
        if step[0] == "drag", !found.contains(where: { $0.node.marks.contains { $0.touches?.contains("drag") == true } }),
           let panned = root.panning?.drag(step, in: tree, on: root) { return .some(panned) }
        #endif
        if step[0] == "drag", found.isEmpty, let turned = tree.lazy.compactMap({ $0.page(showing: step[1]) }).first?(step) { return .some(turned) }
        guard found.count == 1 else { return "Expected one view with a gesture named \(step[1].debugDescription), found \(found.count)" }
        let (play, failure) = play(step)
        guard let play else { return .some(failure) }
        if step[0] == "tap", let inner = neighbor(found[0], step[1], on: root) {
            return .some(run(play, name: step[1], on: root) { _ in [] } first: { inner })
        }
        return .some(run(play, name: step[1], on: root) { self.targets(step[1], in: $0) } first: { found[0] })
    }

    func value(of name: String, in tree: [Node]) -> String? {
        let found = targets(name, in: tree)
        guard found.count == 1, let mark = found[0].node.marks.first else { return nil }
        let symbols = tree.flatMap { $0.leaves() }.filter { $0.isSymbol && $0.kind == "text" && $0.marks.contains { $0 === mark } }
        return symbols.count == 1 ? symbols[0].title : nil
    }

    func tap(_ leaf: Node, on root: ViewTree) -> Bool {
        guard !leaf.marks.isEmpty else { return false }
        let target = Target(node: leaf, name: leaf.identifier ?? leaf.label ?? leaf.title)
        return run(Play(touches: [.init(down: 0, up: 0.05)]), name: "", on: root) { _ in [] } first: { target } == nil
    }

    /// Plays the touches one after another. Each looks for the view again, since an action may have changed the screen.
    private func run(_ play: Play, name: String, on root: ViewTree, again: ([Node]) -> [Target], first: () -> Target) -> String? {
        var (target, start) = (first(), 0.0)
        while true {
            let marks = target.node.marks
            if target.node.disabled == true, target.node.isControl && !target.node.isGesture || !marks.contains(where: \.isEnabled) { return "\(name) is disabled" }
            if marks.contains(where: { $0.rank == .blocks }) { return "\(name) takes no touches, because of allowsHitTesting(false)" }
            start = round(play, from: start, target, on: root)
            guard play.touch(from: start) != nil else { return nil }
            let next = again(Host.settled(root))
            guard Host.unsupported == nil, next.count == 1 else { return nil }
            target = next[0]
        }
    }

    func listeners(_ play: Play, _ target: Target, on root: ViewTree) -> [Listener] {
        // The innermost comes first.
        var listeners: [Listener] = []
        let control = target.node.labelSteps ?? 0
        func press() {
            guard target.node.isControl, !target.node.isGesture, let tap = target.node.tap else { return }
            listeners.append((target.node.kind == "field" ? .simultaneous : .normal, { play, start in
                guard play.pair == nil, let touch = play.touches.first(where: { $0.down >= start }), !touch.cancelled, touch.leaves(10, after: touch.down) == touch.up else {
                    return TouchMark.Outcome(moments: [])
                }
                return TouchMark.Outcome(moments: [(touch.up, [tap])], success: (touch.up, touch.up))
            }))
        }
        var selects: Bool?
        for (index, step) in target.node.steps.enumerated() {
            if index == control { press() }
            guard case .place(let mark) = step else { continue }
            if selects == nil { selects = (mark as? SelectMark)?.isOn }
            guard let mark = mark as? TouchMark, selects != true || mark.touches != ["press"] || target.node.kind != "text" || target.node.isSymbol else { continue }
            if mark.coversInside { listeners = [] }
            if mark.isEnabled { listeners.append((mark.rank, mark.ready(play, target.name, in: root))) }
        }
        if control >= target.node.steps.count { press() }
        return listeners
    }

    private func round(_ play: Play, from start: Double, _ target: Target, on root: ViewTree) -> Double {
        playRound(play, from: start, listeners: listeners(play, target, on: root), on: root)
    }

    @discardableResult
    func playRound(_ play: Play, from start: Double, listeners: [Listener], on root: ViewTree,
                   after previous: Double = -.infinity, through now: Double = .infinity) -> Double {
        let ranked = listeners.filter { $0.rank == .high }.reversed() + listeners.filter { $0.rank == .normal }
        var end = play.touch(from: start)!.up
        var outcomes = listeners.filter { $0.rank == .simultaneous }.reversed().map { $0.hears(play, start) }
        for case let success? in outcomes.map(\.success) { end = max(end, success.end) }
        var time = start
        repeat {
            let heard = ranked.map { $0.hears(play, time) }
            var winner = heard.firstIndex { $0.success != nil }
            // A finger held long enough is a long press, even if a tap inside would take it on lifting.
            if let first = winner, let long = heard.firstIndex(where: { $0.isLong && ($0.success?.at ?? .infinity) < heard[first].success!.at }) { winner = long }
            // A single tap waits for a double one, wherever that is.
            if let first = winner, heard[first].taps == 1, let double = heard.firstIndex(where: { $0.taps > 1 && $0.success != nil }) { winner = double }
            outcomes += heard[..<(winner ?? heard.count)].filter { $0.success == nil }
            if let winner { outcomes.append(heard[winner]) }
            if play.origin != nil, let winner {
                outcomes += heard.dropFirst(winner + 1).filter { $0.isLong && $0.success == nil }
            }
            let over = winner.map { heard[$0].success!.end } ?? time
            // A touch belongs to one gesture until it lifts.
            time = play.touches.first { $0.up > time && $0.up >= over }?.up ?? .infinity
            end = max(end, time)
        } while time < end

        let due = outcomes.flatMap(\.moments).filter { $0.time > previous && $0.time <= now }
        let moments = due.enumerated().sorted { a, b in (a.element.time, a.offset) < (b.element.time, b.offset) }.map(\.element)
        for (index, moment) in moments.enumerated() {
            for action in moment.actions { action() }
            // The screen follows between two moments, as while a finger moves.
            if !moment.actions.isEmpty, index + 1 < moments.count, moments[index + 1].time > moment.time {
                _ = Host.settled(root)
                if Host.unsupported != nil { return .infinity }
            }
        }
        return end
    }
}

extension Node {
    /// The gestures around this view, the innermost first.
    var marks: [TouchMark] {
        steps.compactMap { if case .place(let mark) = $0 { mark as? TouchMark } else { nil } }
    }
}

extension View {
    func touch(_ rank: TouchMark.Rank, _ recognizer: @escaping @MainActor () -> _Recognizer<some Any>, coversInside: Bool = false) -> Group {
        let group = group
        return Group { tree in
            if tree.touching == nil { tree.touching = Toucher() }
            let mark = TouchMark(rank, recognizer(), isEnabled: tree.environment.isEnabled, coversInside: coversInside)
            return tree.render(group).map { node in
                if tree.windows, node.isGesture, node.disabled == true { return node }
                var node = node
                node.steps.append(.place(mark))
                return node
            }
        }
    }

    private func gesture(_ rank: TouchMark.Rank, _ gesture: some Gesture, _ mask: GestureMask) -> Group {
        let nothing = _Recognizer<Never>(steps: []) { _, _ in _Moments() }
        if mask.contains(.gesture) { return touch(rank, { gesture._recognizer() }, coversInside: !mask.contains(.subviews)) }
        return mask.contains(.subviews) ? group : touch(rank, { nothing }, coversInside: true)
    }

    public func gesture(_ gesture: some Gesture, including mask: GestureMask = .all) -> some View { self.gesture(.normal, gesture, mask) }
    public func gesture(_ gesture: some Gesture, isEnabled: Bool) -> some View { self.gesture(.normal, gesture, isEnabled ? .all : .subviews) }
    public func gesture(_ gesture: some Gesture, name: String, isEnabled: Bool = true) -> some View { self.gesture(gesture, isEnabled: isEnabled) }
    public func highPriorityGesture(_ gesture: some Gesture, including mask: GestureMask = .all) -> some View { self.gesture(.high, gesture, mask) }
    public func highPriorityGesture(_ gesture: some Gesture, isEnabled: Bool) -> some View { self.gesture(.high, gesture, isEnabled ? .all : .subviews) }
    public func simultaneousGesture(_ gesture: some Gesture, including mask: GestureMask = .all) -> some View { self.gesture(.simultaneous, gesture, mask) }
    public func simultaneousGesture(_ gesture: some Gesture, isEnabled: Bool) -> some View {
        self.gesture(.simultaneous, gesture, isEnabled ? .all : .subviews)
    }

    public func onTapGesture(count: Int = 1, perform action: @escaping () -> Void) -> some View {
        let label = count == 1 ? group.tapped(action) : group
        return label.touch(.normal) { TapGesture(count: count).onEnded(action)._recognizer() }
    }

    public func onLongPressGesture(
        minimumDuration: Double = 0.5, maximumDistance: CGFloat = 10, perform action: @escaping () -> Void,
        onPressingChanged: ((Bool) -> Void)? = nil
    ) -> some View {
        touch(.normal) {
            LongPressGesture(minimumDuration: minimumDuration, maximumDistance: maximumDistance)._recognizer().adding { moment in
                {
                    if moment.kind == .ended { action() }
                    onPressingChanged?(moment.kind == .changed)
                }
            }
        }
    }
    public func onLongPressGesture(
        minimumDuration: Double = 0.5, maximumDistance: CGFloat = 10, pressing: ((Bool) -> Void)?, perform action: @escaping () -> Void
    ) -> some View {
        onLongPressGesture(minimumDuration: minimumDuration, maximumDistance: maximumDistance, perform: action, onPressingChanged: pressing)
    }
}
