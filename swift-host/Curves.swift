import Glibc

/// A spring by its physics. A duration and a bounce are another way to say stiffness and damping, as Apple documents.
public struct Spring: Hashable, Sendable {
    public var mass: Double
    public var stiffness: Double
    public var damping: Double

    public init(mass: Double = 1, stiffness: Double, damping: Double, allowOverDamping: Bool = false) {
        (self.mass, self.stiffness) = (mass, stiffness)
        self.damping = allowOverDamping ? damping : min(damping, 2 * (stiffness * mass).squareRoot())
    }
    public init(response: Double, dampingRatio: Double) {
        let pace = 2 * Double.pi / max(response, 1e-5)
        (mass, stiffness, damping) = (1, pace * pace, 2 * dampingRatio * pace)
    }
    public init(duration: Double = 0.5, bounce: Double = 0) {
        self.init(response: duration, dampingRatio: bounce >= 0 ? 1 - bounce : 1 / (1 + bounce))
    }

    public static let smooth = Spring()
    public static let snappy = Spring(duration: 0.5, bounce: 0.15)
    public static let bouncy = Spring(duration: 0.5, bounce: 0.3)
    public static func smooth(duration: Double = 0.5, extraBounce: Double = 0) -> Spring { Spring(duration: duration, bounce: extraBounce) }
    public static func snappy(duration: Double = 0.5, extraBounce: Double = 0) -> Spring { Spring(duration: duration, bounce: 0.15 + extraBounce) }
    public static func bouncy(duration: Double = 0.5, extraBounce: Double = 0) -> Spring { Spring(duration: duration, bounce: 0.3 + extraBounce) }

    private var pace: Double { (stiffness / mass).squareRoot() }
    public var dampingRatio: Double { damping / (2 * (stiffness * mass).squareRoot()) }
    public var response: Double { 2 * .pi / pace }
    public var duration: Double { response }
    public var bounce: Double { dampingRatio <= 1 ? 1 - dampingRatio : 1 / dampingRatio - 1 }

    /// What is left of a way of 1 after `time`, and how fast that changes, for a start at `speed` toward the target.
    func rest(_ time: Double, speed: Double = 0) -> (left: Double, change: Double) {
        let ratio = dampingRatio, pace = pace, slope = -speed
        if ratio == 1 {
            let b = slope + pace, fade = exp(-pace * time)
            return ((1 + b * time) * fade, (b - pace * (1 + b * time)) * fade)
        }
        if ratio < 1 {
            let turn = pace * (1 - ratio * ratio).squareRoot(), drop = ratio * pace
            let b = (slope + drop) / turn, fade = exp(-drop * time), (c, s) = (cos(turn * time), sin(turn * time))
            let left = fade * (c + b * s)
            return (left, fade * turn * (b * c - s) - drop * left)
        }
        let wide = pace * (ratio * ratio - 1).squareRoot(), slow = -ratio * pace + wide, fast = -ratio * pace - wide
        let b = (slow - slope) / (slow - fast), a = 1 - b
        return (a * exp(slow * time) + b * exp(fast * time), a * slow * exp(slow * time) + b * fast * exp(fast * time))
    }

    /// When the spring stays this close to its end.
    func settles(within share: Double, speed: Double = 0) -> Double {
        guard damping > 0 else { return .infinity }
        let slowest = dampingRatio <= 1 ? dampingRatio * pace : pace * (dampingRatio - (dampingRatio * dampingRatio - 1).squareRoot())
        var time = (log(1 / share) + 4) / slowest
        while time > 0 {
            let left = rest(time, speed: speed).left
            if abs(left) > share { break }
            time -= 1.0 / 120
        }
        return max(0, time + 1.0 / 120)
    }

    public init(settlingDuration: Double, dampingRatio: Double, epsilon: Double = 0.001) {
        let ratio = max(dampingRatio, 1e-3), share = ratio < 1 ? epsilon * (1 - ratio * ratio).squareRoot() / ratio : epsilon
        self.init(response: 2 * .pi * ratio * max(settlingDuration, 1e-5) / log(1 / share), dampingRatio: ratio)
    }
    /// Apple's rule for this number is not known. This one is up to a third shorter.
    public var settlingDuration: Double { settles(within: 0.001) }
    public func value<V: VectorArithmetic>(target: V, initialVelocity: V = .zero, time: Double) -> V {
        let still = rest(time), pushed = rest(time, speed: 1)
        return target.scaled(by: 1 - still.left) + initialVelocity.scaled(by: still.left - pushed.left)
    }
    public func velocity<V: VectorArithmetic>(target: V, initialVelocity: V = .zero, time: Double) -> V {
        let still = rest(time), pushed = rest(time, speed: 1)
        return target.scaled(by: -still.change) + initialVelocity.scaled(by: still.change - pushed.change)
    }
}

public protocol CustomAnimation: Hashable, Sendable {
    func animate<V: VectorArithmetic>(value: V, time: Double, context: inout AnimationContext<V>) -> V?
    func velocity<V: VectorArithmetic>(value: V, time: Double, context: AnimationContext<V>) -> V?
    func shouldMerge<V: VectorArithmetic>(previous: Animation, value: V, time: Double, context: inout AnimationContext<V>) -> Bool
}
extension CustomAnimation {
    public func velocity<V: VectorArithmetic>(value: V, time: Double, context: AnimationContext<V>) -> V? { nil }
    public func shouldMerge<V: VectorArithmetic>(previous: Animation, value: V, time: Double, context: inout AnimationContext<V>) -> Bool { false }
}

public protocol AnimationStateKey { associatedtype Value; static var defaultValue: Value { get } }
public struct AnimationState<V: VectorArithmetic> {
    private var values: [ObjectIdentifier: Any] = [:]
    public init() {}
    public subscript<Key: AnimationStateKey>(key: Key.Type) -> Key.Value {
        get { values[ObjectIdentifier(key)] as? Key.Value ?? Key.defaultValue }
        set { values[ObjectIdentifier(key)] = newValue }
    }
}
public struct AnimationContext<V: VectorArithmetic> {
    public var state = AnimationState<V>()
    public var isLogicallyComplete = false
}

struct AnyCustomAnimation: Hashable, Sendable {
    let base: any CustomAnimation
    init(_ base: any CustomAnimation) { self.base = base }
    static func == (a: Self, b: Self) -> Bool { AnyHashable(a.base) == AnyHashable(b.base) }
    func hash(into hasher: inout Hasher) { base.hash(into: &hasher) }
}

extension Animation {
    public var base: any CustomAnimation {
        if case .custom(let custom) = curve { return custom.base }
        return Built(curve: curve)
    }

    private enum Rounds: AnimationStateKey { static var defaultValue: (done: Int, start: Double) { (0, 0) } }

    struct Built: CustomAnimation {
        let curve: Curve
        func animate<V: VectorArithmetic>(value: V, time: Double, context: inout AnimationContext<V>) -> V? {
            if let end = curve.logicalEnd, time >= end { context.isLogicallyComplete = true }
            switch curve {
            case .delay(let inner, let delay) where inner.repeats:
                return time < delay ? .zero : Built(curve: inner).animate(value: value, time: time - delay, context: &context)
            case .speed(let inner, let speed) where inner.repeats:
                return Built(curve: inner).animate(value: value, time: time * speed, context: &context)
            case .repeats(let round, let count, let reverses):
                // A round begins when an app asks and the one before it is over, so rounds drift with the times that it asks for.
                var rounds = context.state[Rounds.self]
                var inside = AnimationContext<V>()
                var part = Animation(round).base.animate(value: value, time: time - rounds.start, context: &inside)
                if part == nil {
                    rounds = (rounds.done + 1, time)
                    context.state[Rounds.self] = rounds
                    if let count, rounds.done >= max(1, count) { return nil }
                    part = Animation(round).base.animate(value: value, time: 0, context: &inside)
                }
                return part.map { reverses && rounds.done % 2 == 1 ? value - $0 : $0 }
            default: break
            }
            return (time > 0 && time == curve.length ? 1 : curve.part(at: time)).map { value.scaled(by: $0) }
        }
    }
}

/// How far a change is after some seconds: 0 at the old value and 1 at the new one. Springs go past 1 and come back.
/// The numbers follow recordings of `CustomAnimation.animate` on iOS 27.2.
indirect enum Curve: Hashable, Sendable {
    case bezier(Double, Double, Double, Double, duration: Double)
    /// `.spring` and its relatives, which move in small steps.
    case fluid(Spring)
    /// `.interpolatingSpring`, which follows the formula.
    case spring(Spring, velocity: Double)
    case delay(Curve, Double)
    case speed(Curve, Double)
    case repeats(Curve, Int?, Bool)
    case custom(AnyCustomAnimation)

    /// Whether it repeats, perhaps with a delay or at another speed.
    var repeats: Bool {
        switch self {
        case .delay(let curve, _), .speed(let curve, _): curve.repeats
        case .repeats: true
        default: false
        }
    }

    /// Nil once it is over.
    func part(at time: Double) -> Double? {
        switch self {
        case .bezier(let x1, let y1, let x2, let y2, let duration):
            guard time < duration else { return nil }
            let share = max(0, time / duration)
            return x1 == y1 && x2 == y2 ? share : UnitCurve(x1, y1, x2, y2).value(at: share)
        case .fluid(let spring):
            var part: Double?
            Self.walk(spring) { now, place, _, _ in
                part = place
                return now + Self.stride < time
            } atRest: { part = nil }
            return part
        case .spring(let spring, let velocity):
            return time < length ? 1 - spring.rest(max(0, time), speed: velocity).left : nil
        case .delay(let curve, let delay): return time < delay ? 0 : curve.part(at: time - delay)
        case .speed(let curve, let speed): return curve.part(at: time * speed)
        case .repeats(let curve, _, let reverses):
            let turn = curve.length
            guard turn > 0, time < length else { return nil }
            guard turn.isFinite else { return curve.part(at: time) }
            let done = (time / turn).rounded(.down), part = curve.part(at: time - done * turn) ?? 1
            return reverses && Int(done) % 2 == 1 ? 1 - part : part
        case .custom(let custom):
            var context = AnimationContext<Double>()
            return custom.base.animate(value: 1.0, time: time, context: &context)
        }
    }

    /// How much of a way is left that a spring began and others took over. Each spring has the seconds since it started.
    static func left(through springs: [(spring: Spring, time: Double)]) -> Double {
        var place = 1.0, speed = 0.0
        for (i, (spring, time)) in springs.enumerated() {
            let (k, c) = (spring.stiffness / spring.mass, spring.damping / spring.mass)
            let steps = max(1, ((time - (i + 1 < springs.count ? springs[i + 1].time : 0)) / stride - 1e-6).rounded(.up))
            for _ in 0..<Int(min(steps, 200_000)) {
                speed -= (k * place + c * speed) * stride
                place += speed * stride
            }
        }
        return place
    }

    private static let stride = 1.0 / 300

    /// Follows a spring step by step while `goOn` says so, and until it is slow and hardly pulled. Apple measures that in the
    /// units of the value, so a short way ends earlier. This takes a way of 50 points for all.
    private static func walk(_ spring: Spring, _ goOn: (_ time: Double, _ place: Double, _ speed: Double, _ pull: Double) -> Bool, atRest: () -> Void) {
        let (k, c) = (spring.stiffness / spring.mass, spring.damping / spring.mass)
        var (time, place, speed, pull) = (0.0, 0.0, 0.0, k)
        while goOn(time, place, speed, pull) {
            speed += pull * stride
            place += speed * stride
            time += stride
            pull = k * (1 - place) - c * speed
            if abs(speed) * 50 < 3, abs(pull) * 50 < 3 { return atRest() }
        }
    }

    var length: Double {
        switch self {
        case .bezier(_, _, _, _, let duration): return duration
        case .fluid(let spring):
            guard spring.damping > 0 else { return .infinity }
            var end = Double.infinity
            var last = 0.0
            Self.walk(spring) { now, _, _, _ in
                last = now
                return now < 600
            } atRest: { end = last + Self.stride }
            return end
        case .spring(let spring, let velocity): return spring.settles(within: 0.0006, speed: velocity)
        case .delay(let curve, let delay): return curve.length + delay
        case .speed(let curve, let speed): return speed > 0 ? curve.length / speed : .infinity
        case .repeats(let curve, let count, _): return count.map { Double(max(1, $0)) * curve.length } ?? .infinity
        case .custom: return .infinity
        }
    }

    /// A spring that takes over the place and speed of one before it, and stops any other animation where it is. Other animations, also `.interpolatingSpring`, start
    /// from where the one before is now, while that one goes on. From recordings on iOS 27.2.
    var merging: Spring? {
        if case .fluid(let spring) = self { spring } else { nil }
    }

    /// For an animation without an end: when it starts to repeat, and how long one round is.
    var round: (start: Double, length: Double)? {
        switch self {
        case .delay(let curve, let delay): return curve.round.map { ($0.start + delay, $0.length) }
        case .speed(let curve, let speed): return speed > 0 ? curve.round.map { ($0.start / speed, $0.length / speed) } : nil
        case .repeats(let curve, nil, let reverses) where curve.length.isFinite: return (0, curve.length * (reverses ? 2 : 1))
        default: return nil
        }
    }

    /// Whether it repeats forever. Then iOS never runs its completion.
    var isEndless: Bool {
        switch self {
        case .delay(let curve, _), .speed(let curve, _): curve.isEndless
        case .repeats(let curve, let count, _): count == nil || curve.isEndless
        default: false
        }
    }

    /// When a completion runs. A spring still settles after that, and says so in the first round if it repeats.
    var logicalLength: Double { logicalEnd ?? length }

    var logicalEnd: Double? {
        switch self {
        case .fluid(let spring): spring.response
        case .spring(let spring, _): 2 * .pi / spring.stiffness.squareRoot()
        case .delay(let curve, let delay): curve.logicalEnd.map { $0 + delay }
        case .speed(let curve, let speed): speed > 0 ? curve.logicalEnd.map { $0 / speed } : nil
        case .repeats(let curve, _, _): curve.logicalEnd
        default: nil
        }
    }
}

public struct UnitCurve: Hashable, Sendable {
    private enum Kind: Hashable { case bezier, circleIn, circleOut, circleInOut }
    private var kind = Kind.bezier
    private var (x1, y1, x2, y2) = (0.0, 0.0, 1.0, 1.0)
    private var isInverse = false

    init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) { (self.x1, self.y1, self.x2, self.y2) = (min(max(x1, 0), 1), y1, min(max(x2, 0), 1), y2) }
    private init(_ kind: Kind) { self.kind = kind }

    public static func bezier(startControlPoint a: UnitPoint, endControlPoint b: UnitPoint) -> UnitCurve { UnitCurve(a.x, a.y, b.x, b.y) }
    public static let linear = UnitCurve(0, 0, 1, 1)
    public static let easeIn = UnitCurve(0.42, 0, 1, 1)
    public static let easeOut = UnitCurve(0, 0, 0.58, 1)
    public static let easeInOut = UnitCurve(0.42, 0, 0.58, 1)
    public static let circularEaseIn = UnitCurve(.circleIn)
    public static let circularEaseOut = UnitCurve(.circleOut)
    public static let circularEaseInOut = UnitCurve(.circleInOut)
    public var inverse: UnitCurve { var curve = self; curve.isInverse.toggle(); return curve }

    private static func along(_ a: Double, _ b: Double, _ t: Double) -> Double {
        ((1 + 3 * a - 3 * b) * t + 3 * b - 6 * a) * t * t + 3 * a * t
    }

    /// Where the first coordinate reaches `goal`. It only grows, so halving always finds it.
    private static func search(_ goal: Double, _ at: (Double) -> Double) -> Double {
        var (low, high) = (0.0, 1.0)
        for _ in 0..<48 {
            let middle = (low + high) / 2
            if at(middle) < goal { low = middle } else { high = middle }
        }
        return (low + high) / 2
    }

    public func value(at progress: Double) -> Double {
        let x = min(max(progress, 0), 1)
        if x == 0 || x == 1 { return x }
        if isInverse { return Self.search(x) { inverse.value(at: $0) } }
        switch kind {
        case .bezier where x1 == y1 && x2 == y2: return x
        case .bezier: return Self.along(y1, y2, Self.search(x) { Self.along(x1, x2, $0) })
        case .circleIn: return 1 - (1 - x * x).squareRoot()
        case .circleOut: return (1 - (1 - x) * (1 - x)).squareRoot()
        case .circleInOut:
            return x < 0.5 ? (1 - (1 - 4 * x * x).squareRoot()) / 2 : (1 + (1 - 4 * (1 - x) * (1 - x)).squareRoot()) / 2
        }
    }
    public func velocity(at progress: Double) -> Double {
        let step = 1e-5, low = max(0, progress - step), high = min(1, progress + step)
        return high > low ? (value(at: high) - value(at: low)) / (high - low) : 0
    }
}

extension Animation {
    public static func timingCurve(_ curve: UnitCurve, duration: Double) -> Animation { Animation(Timed(curve: curve, duration: duration)) }
    private struct Timed: CustomAnimation {
        let curve: UnitCurve, duration: Double
        func animate<V: VectorArithmetic>(value: V, time: Double, context: inout AnimationContext<V>) -> V? {
            time <= duration ? value.scaled(by: curve.value(at: time / max(duration, 1e-9))) : nil
        }
    }
    public static func spring(_ spring: Spring, blendDuration: Double = 0) -> Animation { Animation(.fluid(spring)) }
}
