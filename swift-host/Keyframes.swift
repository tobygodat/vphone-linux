/// The way of one number of a value, piece by piece. The formulas give the numbers of `KeyframeTimeline` on iOS 27.2.
struct KeyframePiece<Data: VectorArithmetic> {
    enum Way {
        case line(UnitCurve)
        case cubic(start: Data?, end: Data?)
        case spring(Spring, start: Data?)
        case jump
    }
    let target: Data
    /// Nil for a spring that takes the time it needs.
    let duration: Double?
    let way: Way
}

public protocol KeyframeTrackContent<Value> {
    associatedtype Value: Animatable
    var _pieces: KeyframePieces<Value> { get }
}
public struct KeyframePieces<Value: Animatable>: KeyframeTrackContent {
    var list: [KeyframePiece<Value.AnimatableData>] = []
    public var _pieces: Self { self }
}
extension KeyframeTrackContent {
    fileprivate func one(_ to: Value, _ duration: Double?, _ way: KeyframePiece<Value.AnimatableData>.Way) -> KeyframePieces<Value> {
        KeyframePieces(list: [KeyframePiece(target: to.animatableData, duration: duration.map { max(0, $0) }, way: way)])
    }
}

/// Links the conformance of a type, as `_needs` in Animatable.swift.
@_optimize(none) @inline(never) public func _moves<Value: Animatable>(_ type: Value.Type) {}

public struct LinearKeyframe<Value: Animatable>: KeyframeTrackContent {
    let to: Value, duration: Double, curve: UnitCurve
    @_alwaysEmitIntoClient public init(_ to: Value, duration: Double, timingCurve: UnitCurve = .linear) {
        _moves(Value.self)
        self.init(to: to, duration, timingCurve)
    }
    @usableFromInline init(to: Value, _ duration: Double, _ timingCurve: UnitCurve) { (self.to, self.duration, curve) = (to, duration, timingCurve) }
    public var _pieces: KeyframePieces<Value> { one(to, duration, .line(curve)) }
}
public struct CubicKeyframe<Value: Animatable>: KeyframeTrackContent {
    let to: Value, duration: Double, start: Value?, end: Value?
    @_alwaysEmitIntoClient public init(_ to: Value, duration: Double, startVelocity: Value? = nil, endVelocity: Value? = nil) {
        _moves(Value.self)
        self.init(to: to, duration, startVelocity, endVelocity)
    }
    @usableFromInline init(to: Value, _ duration: Double, _ startVelocity: Value?, _ endVelocity: Value?) {
        (self.to, self.duration, start, end) = (to, duration, startVelocity, endVelocity)
    }
    public var _pieces: KeyframePieces<Value> { one(to, duration, .cubic(start: start?.animatableData, end: end?.animatableData)) }
}
public struct SpringKeyframe<Value: Animatable>: KeyframeTrackContent {
    let to: Value, duration: Double?, spring: Spring, start: Value?
    @_alwaysEmitIntoClient public init(_ to: Value, duration: Double? = nil, spring: Spring = Spring(), startVelocity: Value? = nil) {
        _moves(Value.self)
        self.init(to: to, duration, spring, startVelocity)
    }
    @usableFromInline init(to: Value, _ duration: Double?, _ spring: Spring, _ startVelocity: Value?) {
        (self.to, self.duration, self.spring, start) = (to, duration, spring, startVelocity)
    }
    public var _pieces: KeyframePieces<Value> { one(to, duration, .spring(spring, start: start?.animatableData)) }
}
public struct MoveKeyframe<Value: Animatable>: KeyframeTrackContent {
    let to: Value
    @_alwaysEmitIntoClient public init(_ to: Value) {
        _moves(Value.self)
        self.init(to: to)
    }
    @usableFromInline init(to: Value) { self.to = to }
    public var _pieces: KeyframePieces<Value> { one(to, 0, .jump) }
}

@resultBuilder public enum KeyframeTrackContentBuilder<Value: Animatable> {
    public static func buildExpression<K: KeyframeTrackContent>(_ keyframe: K) -> K where K.Value == Value { keyframe }
    public static func buildBlock() -> KeyframePieces<Value> { KeyframePieces() }
    public static func buildPartialBlock<K: KeyframeTrackContent>(first: K) -> KeyframePieces<Value> where K.Value == Value { first._pieces }
    public static func buildPartialBlock<K: KeyframeTrackContent>(accumulated: KeyframePieces<Value>, next: K) -> KeyframePieces<Value> where K.Value == Value {
        KeyframePieces(list: accumulated.list + next._pieces.list)
    }
    public static func buildArray(_ parts: [KeyframePieces<Value>]) -> KeyframePieces<Value> { KeyframePieces(list: parts.flatMap(\.list)) }
    public static func buildOptional(_ part: KeyframePieces<Value>?) -> KeyframePieces<Value> { part ?? KeyframePieces() }
    public static func buildEither(first: KeyframePieces<Value>) -> KeyframePieces<Value> { first }
    public static func buildEither(second: KeyframePieces<Value>) -> KeyframePieces<Value> { second }
}

public protocol Keyframes<Value> {
    associatedtype Value
    var _tracks: KeyframeTracks<Value> { get }
}
public struct KeyframeTracks<Value>: Keyframes {
    /// Each needs the value at the start, and returns how long it takes and what it does to a value at a time.
    var list: [(Value) -> (duration: Double, apply: (inout Value, Double) -> Void)] = []
    public var _tracks: Self { self }
}

public struct KeyframeTrack<Root, Value: Animatable, Content: KeyframeTrackContent>: Keyframes where Content.Value == Value {
    let path: WritableKeyPath<Root, Value>
    let content: Content
    public init(_ keyPath: WritableKeyPath<Root, Value>, @KeyframeTrackContentBuilder<Value> content: () -> Content) { (path, self.content) = (keyPath, content()) }
    public init(@KeyframeTrackContentBuilder<Root> content: () -> Content) where Root == Value { (path, self.content) = (\.self, content()) }

    public var _tracks: KeyframeTracks<Root> {
        let (path, pieces) = (path, content._pieces.list)
        return KeyframeTracks(list: [{ initial in
            let track = KeyframeWay(from: initial[keyPath: path].animatableData, pieces)
            return (track.duration, { value, time in value[keyPath: path].animatableData = track.at(time).place })
        }])
    }
}

@resultBuilder public enum KeyframesBuilder<Value> {
    public static func buildExpression<K: Keyframes>(_ track: K) -> KeyframeTracks<Value> where K.Value == Value { track._tracks }
    public static func buildExpression<K: KeyframeTrackContent>(_ keyframe: K) -> KeyframePieces<Value> where K.Value == Value { keyframe._pieces }
    public static func buildBlock() -> KeyframeTracks<Value> { KeyframeTracks() }
    public static func buildPartialBlock(first: KeyframeTracks<Value>) -> KeyframeTracks<Value> { first }
    public static func buildPartialBlock(accumulated: KeyframeTracks<Value>, next: KeyframeTracks<Value>) -> KeyframeTracks<Value> {
        KeyframeTracks(list: accumulated.list + next.list)
    }
    public static func buildPartialBlock(first: KeyframePieces<Value>) -> KeyframePieces<Value> where Value: Animatable { first }
    public static func buildPartialBlock(accumulated: KeyframePieces<Value>, next: KeyframePieces<Value>) -> KeyframePieces<Value> where Value: Animatable {
        KeyframePieces(list: accumulated.list + next.list)
    }
    public static func buildFinalResult(_ tracks: KeyframeTracks<Value>) -> KeyframeTracks<Value> { tracks }
    public static func buildFinalResult(_ pieces: KeyframePieces<Value>) -> KeyframeTracks<Value> where Value: Animatable { KeyframeTrack { pieces }._tracks }
}

/// One track, worked out.
private struct KeyframeWay<Data: VectorArithmetic> {
    private struct Part {
        let start: Double, end: Double
        let at: (Double) -> (place: Data, speed: Data)
    }
    private var parts: [Part] = []
    private let first: Data
    var duration: Double { parts.last?.end ?? 0 }

    init(from first: Data, _ pieces: [KeyframePiece<Data>]) {
        self.first = first
        var (place, speed, time) = (first, Data.zero, 0.0)
        for (index, piece) in pieces.enumerated() {
            let (from, to, incoming, way) = (place, piece.target, speed, piece.target - place)
            var duration = piece.duration ?? 0
            let at: (Double) -> (place: Data, speed: Data)
            switch piece.way {
            case .jump: at = { $0 > 0 ? (to, .zero) : (from, incoming) }
            case .line(let curve):
                let length = duration
                at = { time in
                    guard length > 0 else { return (to, .zero) }
                    return (from + way.scaled(by: curve.value(at: time / length)), way.scaled(by: curve.velocity(at: time / length) / length))
                }
            case .cubic(let start, let end):
                let length = duration, begin = start ?? incoming
                var finish = end ?? .zero
                if end == nil, index + 1 < pieces.count {
                    let next = pieces[index + 1]
                    if case .cubic(let given?, _) = next.way { finish = given } else if length + (next.duration ?? 0) > 0 {
                        finish = (next.target - from).scaled(by: 1 / (length + (next.duration ?? 0)))
                    }
                }
                at = { time in
                    guard length > 0 else { return (to, finish) }
                    let u = time / length, (a, b) = (begin.scaled(by: length), finish.scaled(by: length))
                    let place = way.scaled(by: u * u * (3 - 2 * u)) + a.scaled(by: u * (1 - u) * (1 - u)) + b.scaled(by: u * u * (u - 1))
                    let speed = way.scaled(by: 6 * u * (1 - u)) + a.scaled(by: (1 - u) * (1 - 3 * u)) + b.scaled(by: u * (3 * u - 2))
                    return (from + place, speed.scaled(by: 1 / length))
                }
            case .spring(let spring, let start):
                let begin = start ?? incoming
                at = { time in
                    (from + spring.value(target: way, initialVelocity: begin, time: time), spring.velocity(target: way, initialVelocity: begin, time: time))
                }
                if piece.duration == nil {
                    // iOS tries every tenth of a second.
                    repeat { duration += 0.1 } while duration < 60
                        && { ($0.place - to).magnitudeSquared > 1e-6 || $0.speed.magnitudeSquared > 1e-6 }(at(duration))
                }
            }
            parts.append(Part(start: time, end: time + duration, at: at))
            (place, speed) = at(max(duration, .leastNonzeroMagnitude))
            if case .spring = piece.way, piece.duration == nil { (place, speed) = (to, .zero) }
            time += duration
        }
    }

    func at(_ time: Double) -> (place: Data, speed: Data) {
        guard let last = parts.last else { return (first, .zero) }
        if time > last.end { return (last.at(max(last.end - last.start, .leastNonzeroMagnitude)).place, .zero) }
        let part = parts.first { time <= $0.end + 1e-12 && $0.end > $0.start || time == $0.end && time == 0 && parts.count == 1 } ?? last
        return part.at(max(0, time - part.start))
    }
}

public struct KeyframeTimeline<Value> {
    private let initial: Value
    private let tracks: [(duration: Double, apply: (inout Value, Double) -> Void)]
    public let duration: Double

    public init(initialValue: Value, @KeyframesBuilder<Value> content: () -> some Keyframes<Value>) {
        initial = initialValue
        tracks = content()._tracks.list.map { $0(initialValue) }
        duration = tracks.map(\.duration).max() ?? 0
    }
    public func value(time: Double) -> Value {
        var value = initial
        for track in tracks { track.apply(&value, max(0, time)) }
        return value
    }
    public func value(progress: Double) -> Value { value(time: progress * duration) }
}
