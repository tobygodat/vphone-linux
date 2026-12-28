import Glibc

/// How a change moves from the old value to the new one. See Curves.swift for the numbers.
public struct Animation: Hashable, Sendable {
    let curve: Curve
    init(_ curve: Curve) { self.curve = curve }
    public init<Custom: CustomAnimation>(_ custom: Custom) { curve = .custom(AnyCustomAnimation(custom)) }

    private static func bezier(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, _ duration: Double) -> Animation {
        Animation(.bezier(x1, y1, x2, y2, duration: duration))
    }
    private static func spring(_ duration: Double, _ bounce: Double) -> Animation {
        Animation(.fluid(Spring(duration: duration, bounce: bounce)))
    }

    public static let `default` = spring(0.5, 0)
    public static let linear = linear(duration: 0.35)
    public static let easeIn = easeIn(duration: 0.35)
    public static let easeOut = easeOut(duration: 0.35)
    public static let easeInOut = easeInOut(duration: 0.35)
    public static let spring = spring(0.5, 0)
    public static let interactiveSpring = spring(0.15, 0.15)
    public static let interpolatingSpring = interpolatingSpring(duration: 0.5)
    public static let smooth = spring(0.5, 0)
    public static let snappy = spring(0.5, 0.15)
    public static let bouncy = spring(0.5, 0.3)

    public static func linear(duration: Double) -> Animation { bezier(0, 0, 1, 1, duration) }
    public static func easeIn(duration: Double) -> Animation { bezier(0.42, 0, 1, 1, duration) }
    public static func easeOut(duration: Double) -> Animation { bezier(0, 0, 0.58, 1, duration) }
    public static func easeInOut(duration: Double) -> Animation { bezier(0.42, 0, 0.58, 1, duration) }
    public static func timingCurve(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, duration: Double = 0.35) -> Animation {
        bezier(x1, y1, x2, y2, duration)
    }

    @_disfavoredOverload public static func spring(response: Double = 0.5, dampingFraction: Double = 0.825, blendDuration: Double = 0) -> Animation {
        Animation(.fluid(Spring(response: response, dampingRatio: dampingFraction)))
    }
    public static func spring(duration: Double = 0.5, bounce: Double = 0, blendDuration: Double = 0) -> Animation {
        spring(duration, bounce)
    }
    @_disfavoredOverload public static func interactiveSpring(response: Double = 0.15, dampingFraction: Double = 0.86, blendDuration: Double = 0.25) -> Animation {
        spring(response: response, dampingFraction: dampingFraction)
    }
    public static func interactiveSpring(duration: Double = 0.15, extraBounce: Double = 0, blendDuration: Double = 0.25) -> Animation {
        spring(duration, 0.15 + extraBounce)
    }
    public static func interpolatingSpring(mass: Double = 1, stiffness: Double, damping: Double, initialVelocity: Double = 0) -> Animation {
        Animation(.spring(Spring(mass: mass, stiffness: stiffness, damping: damping), velocity: initialVelocity))
    }
    public static func interpolatingSpring(duration: Double = 0.5, bounce: Double = 0, initialVelocity: Double = 0) -> Animation {
        Animation(.spring(Spring(duration: duration, bounce: bounce), velocity: initialVelocity))
    }
    public static func smooth(duration: Double = 0.5, extraBounce: Double = 0) -> Animation { spring(duration, extraBounce) }
    public static func snappy(duration: Double = 0.5, extraBounce: Double = 0) -> Animation { spring(duration, 0.15 + extraBounce) }
    public static func bouncy(duration: Double = 0.5, extraBounce: Double = 0) -> Animation { spring(duration, 0.3 + extraBounce) }

    public func delay(_ delay: Double) -> Animation { Animation(.delay(curve, delay)) }
    public func speed(_ speed: Double) -> Animation { Animation(.speed(curve, speed)) }
    public func repeatCount(_ count: Int, autoreverses: Bool = true) -> Animation { Animation(.repeats(curve, count, autoreverses)) }
    /// A check that doesn't pump draws an animation without an end in the state it moves to.
    public func repeatForever(autoreverses: Bool = true) -> Animation { Animation(.repeats(curve, nil, autoreverses)) }
}

extension Animation {
    /// Runs a completion at the end of an animation.
    static func finish(_ animation: Animation?, removed: Bool, _ action: @escaping () -> Void) {
        if animation?.curve.isEndless == true { return }
        let length = animation.map { removed ? $0.curve.length : $0.curve.logicalLength } ?? 0
        #if VPHONE_EVENTUALLY
        AnimationEnds.add(due: Motion.clock + length, action)
        #else
        AnimationEnds.add(due: length, action)
        #endif
    }
}

public struct AnimationCompletionCriteria: Hashable, Sendable {
    private let name: String
    public static let logicallyComplete = Self(name: "logicallyComplete")
    public static let removed = Self(name: "removed")
}

public struct Transaction {
    public var animation: Animation?
    public var disablesAnimations = false
    public var isContinuous = false
    public init() {}
    public init(animation: Animation?) { self.animation = animation }

    /// Runs on the main thread, after the screen that the action led to.
    public mutating func addAnimationCompletion(
        criteria: AnimationCompletionCriteria = .logicallyComplete, _ completion: @escaping () -> Void
    ) {
        Animation.finish(animation, removed: criteria == .removed, completion)
    }
}

public func withAnimation<Result>(_ animation: Animation? = .default, _ body: () throws -> Result) rethrows -> Result {
    try withTransaction(Transaction(animation: animation), body)
}

public func withAnimation<Result>(
    _ animation: Animation? = .default, completionCriteria: AnimationCompletionCriteria = .logicallyComplete,
    _ body: () throws -> Result, completion: @escaping () -> Void
) rethrows -> Result {
    let result = try withAnimation(animation, body)
    Animation.finish(animation, removed: completionCriteria == .removed, completion)
    return result
}

public func withTransaction<Result>(_ transaction: Transaction, _ body: () throws -> Result) rethrows -> Result {
    #if VPHONE_EVENTUALLY
    let outer = Motion.given
    Motion.given = transaction
    defer { Motion.given = outer }
    #endif
    return try body()
}

/// Runs with one value of the transaction changed.
public func withTransaction<Value, Result>(
    _ path: WritableKeyPath<Transaction, Value>, _ value: Value, _ body: () throws -> Result
) rethrows -> Result {
    var transaction = Transaction()
    transaction[keyPath: path] = value
    return try withTransaction(transaction, body)
}

extension Binding {
    /// The setter also gets the animation of the change, as far as the build knows of any.
    public init(get: @escaping () -> Value, set: @escaping (Value, Transaction) -> Void) {
        #if VPHONE_EVENTUALLY
        self.init(get: get, set: { set($0, Motion.given ?? Transaction()) })
        #else
        self.init(get: get, set: { set($0, Transaction()) })
        #endif
    }
    public func animation(_ animation: Animation? = .default) -> Binding { transaction(Transaction(animation: animation)) }
    public func transaction(_ transaction: Transaction) -> Binding {
        #if VPHONE_EVENTUALLY
        setting { set in withTransaction(transaction, set) }
        #else
        self
        #endif
    }
}

public struct ContentTransition: Hashable, Sendable {
    let name: String
    /// Where new digits come from, for motion.py: "up" from below, "down" from above, or a number that tells it by growing.
    var roll = ""
    public static let identity = Self(name: "identity")
    public static let interpolate = Self(name: "interpolate")
    public static let opacity = Self(name: "opacity")
    public static func numericText(countsDown: Bool = false) -> Self { Self(name: "numeric", roll: countsDown ? "\"down\"" : "\"up\"") }
    public static func numericText(value: Double) -> Self { Self(name: "numeric", roll: value.isFinite ? "\(value)" : "\"up\"") }
}

struct MovingModifier<Base: ViewModifier>: ViewModifier {
    let base: Base
    let change: (inout Transaction) -> Void
    func body(content: Content) -> Group { _apply(to: content.group) }
    func _apply(to content: Group) -> Group {
        #if VPHONE_EVENTUALLY
        if let motion = Motion.current { return motion.scope(base, on: content, change) }
        #endif
        return base._apply(to: content)
    }
}

extension ViewModifier {
    public func animation(_ animation: Animation?) -> some ViewModifier { transaction { if !$0.disablesAnimations { $0.animation = animation } } }
    public func transaction(_ transform: @escaping (inout Transaction) -> Void) -> some ViewModifier { MovingModifier(base: self, change: transform) }
}

extension View {
    #if VPHONE_EVENTUALLY
    /// The animations of `change` apply to this view and what is in it.
    private func moving(_ change: @escaping (inout Transaction) -> Void) -> Group {
        guard let motion = Motion.current else { return group }
        return motion.scope(group, change)
    }
    #else
    private func moving(_ change: @escaping (inout Transaction) -> Void) -> Group { group }
    #endif

    public func animation(_ animation: Animation?) -> some View {
        moving { if !$0.disablesAnimations { $0.animation = animation } }
    }
    public func animation<Value: Equatable>(_ animation: Animation?, value: Value) -> some View {
        #if VPHONE_EVENTUALLY
        guard let motion = Motion.current else { return group }
        return motion.scope(group, when: value) { if !$0.disablesAnimations { $0.animation = animation } }
        #else
        return group
        #endif
    }
    public func animation<V: View>(_ animation: Animation?, @ViewBuilder body: (Group) -> V) -> some View {
        body(group).animation(animation)
    }
    public func transition(_ transition: AnyTransition) -> some View {
        #if VPHONE_EVENTUALLY
        guard Motion.current != nil else { return group }
        return transition.mark(group)
        #else
        return group
        #endif
    }
    public func contentTransition(_ transition: ContentTransition) -> some View {
        #if VPHONE_EVENTUALLY
        guard Motion.current != nil else { return group }
        return Motion.roll(group, transition.roll)
        #else
        return group
        #endif
    }
    public func transaction(_ transform: @escaping (inout Transaction) -> Void) -> some View { moving(transform) }
    public func transaction<Value: Equatable>(value: Value, _ transform: @escaping (inout Transaction) -> Void) -> some View {
        #if VPHONE_EVENTUALLY
        guard let motion = Motion.current else { return group }
        return motion.scope(group, when: value, transform)
        #else
        return group
        #endif
    }
}
