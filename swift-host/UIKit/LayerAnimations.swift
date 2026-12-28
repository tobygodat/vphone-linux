import Foundation
@_spi(Resources) import SwiftUI

public struct CAMediaTimingFunctionName: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let linear = Self(rawValue: "linear"), easeIn = Self(rawValue: "easeIn"), easeOut = Self(rawValue: "easeOut")
    public static let easeInEaseOut = Self(rawValue: "easeInEaseOut"), `default` = Self(rawValue: "default")
}
public struct CAMediaTimingFillMode: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let forwards = Self(rawValue: "forwards"), backwards = Self(rawValue: "backwards"), both = Self(rawValue: "both"), removed = Self(rawValue: "removed")
}
public struct CAAnimationCalculationMode: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let linear = Self(rawValue: "linear"), discrete = Self(rawValue: "discrete"), paced = Self(rawValue: "paced")
    public static let cubic = Self(rawValue: "cubic"), cubicPaced = Self(rawValue: "cubicPaced")
}
public struct CAAnimationRotationMode: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let rotateAuto = Self(rawValue: "auto"), rotateAutoReverse = Self(rawValue: "autoReverse")
}
public struct CAValueFunctionName: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let rotateX = Self(rawValue: "rotateX"), rotateY = Self(rawValue: "rotateY"), rotateZ = Self(rawValue: "rotateZ")
    public static let scale = Self(rawValue: "scale"), scaleX = Self(rawValue: "scaleX"), scaleY = Self(rawValue: "scaleY"), scaleZ = Self(rawValue: "scaleZ")
    public static let translate = Self(rawValue: "translate"), translateX = Self(rawValue: "translateX")
    public static let translateY = Self(rawValue: "translateY"), translateZ = Self(rawValue: "translateZ")
}
public final class CAValueFunction: NSObject, @unchecked Sendable {
    public let name: CAValueFunctionName
    public init?(name: CAValueFunctionName) { self.name = name }
}
public struct CATransitionType: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let fade = Self(rawValue: "fade"), moveIn = Self(rawValue: "moveIn"), push = Self(rawValue: "push"), reveal = Self(rawValue: "reveal")
}
public struct CATransitionSubtype: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let fromRight = Self(rawValue: "fromRight"), fromLeft = Self(rawValue: "fromLeft"), fromTop = Self(rawValue: "fromTop"), fromBottom = Self(rawValue: "fromBottom")
}

open class CAMediaTimingFunction: NSObject, @unchecked Sendable {
    private let points: [Float]
    public init(controlPoints x1: Float, _ y1: Float, _ x2: Float, _ y2: Float) { points = [0, 0, x1, y1, x2, y2, 1, 1] }
    public convenience init(name: CAMediaTimingFunctionName) {
        switch name {
        case .linear: self.init(controlPoints: 0, 0, 1, 1)
        case .easeIn: self.init(controlPoints: 0.42, 0, 1, 1)
        case .easeOut: self.init(controlPoints: 0, 0, 0.58, 1)
        case .easeInEaseOut: self.init(controlPoints: 0.42, 0, 0.58, 1)
        default: self.init(controlPoints: 0.25, 0.1, 0.25, 1)
        }
    }
    open func getControlPoint(at index: Int, values: UnsafeMutablePointer<Float>) { (values[0], values[1]) = (points[index * 2], points[index * 2 + 1]) }
}

public protocol CAMediaTiming: AnyObject {
    var beginTime: CFTimeInterval { get set }
    var duration: CFTimeInterval { get set }
    var speed: Float { get set }
    var timeOffset: CFTimeInterval { get set }
    var repeatCount: Float { get set }
    var repeatDuration: CFTimeInterval { get set }
    var autoreverses: Bool { get set }
    var fillMode: CAMediaTimingFillMode { get set }
}
public protocol CAAction { func run(forKey event: String, object: Any, arguments: [AnyHashable: Any]?) }
extension NSNull: CAAction { public func run(forKey event: String, object: Any, arguments: [AnyHashable: Any]?) {} }

public protocol CAAnimationDelegate: AnyObject {
    func animationDidStart(_ animation: CAAnimation)
    func animationDidStop(_ animation: CAAnimation, finished: Bool)
}
extension CAAnimationDelegate {
    public func animationDidStart(_ animation: CAAnimation) {}
    public func animationDidStop(_ animation: CAAnimation, finished: Bool) {}
}

/// A layer doesn't move here. It shows its own values at once, and an animation only takes its time and tells its delegate.
open class CAAnimation: NSObject, CAMediaTiming, CAAction, @unchecked Sendable {
    public required override init() {}
    open var beginTime: CFTimeInterval = 0, duration: CFTimeInterval = 0, timeOffset: CFTimeInterval = 0, repeatDuration: CFTimeInterval = 0
    open var speed: Float = 1, repeatCount: Float = 0
    open var autoreverses = false, isRemovedOnCompletion = true
    open var fillMode = CAMediaTimingFillMode.removed
    open var timingFunction: CAMediaTimingFunction?
    /// Kept until the animation is over, as on Apple.
    open var delegate: (any CAAnimationDelegate)?
    open var preferredFrameRateRange = CAFrameRateRange.default
    private var values: [String: Any] = [:]
    open func setValue(_ value: Any?, forKey key: String) { values[key] = value }
    open func value(forKey key: String) -> Any? { values[key] }
    open func run(forKey event: String, object: Any, arguments: [AnyHashable: Any]?) { (object as? CALayer)?.add(self, forKey: event) }

    open override func copy() -> Any {
        let made = type(of: self).init()
        made.take(from: self)
        return made
    }
    func take(from other: CAAnimation) {
        (beginTime, duration, timeOffset, repeatDuration) = (other.beginTime, other.duration, other.timeOffset, other.repeatDuration)
        (speed, repeatCount, autoreverses, isRemovedOnCompletion) = (other.speed, other.repeatCount, other.autoreverses, other.isRemovedOnCompletion)
        (fillMode, timingFunction, delegate, values) = (other.fillMode, other.timingFunction, other.delegate, other.values)
        preferredFrameRateRange = other.preferredFrameRateRange
    }

    /// How long it lasts with its repeats. Infinite if it never ends.
    var length: TimeInterval {
        guard speed > 0 else { return .infinity }
        let once = (duration > 0 ? duration : CATransaction.animationDuration()) * (autoreverses ? 2 : 1)
        return (repeatDuration > 0 ? repeatDuration : once * Double(repeatCount > 0 ? repeatCount : 1)) / Double(speed)
    }
}

open class CAPropertyAnimation: CAAnimation, @unchecked Sendable {
    public required init() {}
    public convenience init(keyPath path: String?) { self.init(); keyPath = path }
    open var keyPath: String?
    open var isAdditive = false, isCumulative = false
    open var valueFunction: CAValueFunction?
    override func take(from other: CAAnimation) {
        super.take(from: other)
        guard let other = other as? CAPropertyAnimation else { return }
        (keyPath, isAdditive, isCumulative, valueFunction) = (other.keyPath, other.isAdditive, other.isCumulative, other.valueFunction)
    }
}
open class CABasicAnimation: CAPropertyAnimation, @unchecked Sendable {
    open var fromValue: Any?, toValue: Any?, byValue: Any?
    override func take(from other: CAAnimation) {
        super.take(from: other)
        guard let other = other as? CABasicAnimation else { return }
        (fromValue, toValue, byValue) = (other.fromValue, other.toValue, other.byValue)
    }
}
open class CASpringAnimation: CABasicAnimation, @unchecked Sendable {
    open var mass: CGFloat = 1, stiffness: CGFloat = 100, damping: CGFloat = 10, initialVelocity: CGFloat = 0
    open var allowsOverdamping = false
    /// Until the spring is within a thousandth of its end.
    open var settlingDuration: CFTimeInterval { damping > 0 ? Double(2 * mass / damping) * 6.9 : .infinity }
    override func take(from other: CAAnimation) {
        super.take(from: other)
        guard let other = other as? CASpringAnimation else { return }
        (mass, stiffness, damping, initialVelocity, allowsOverdamping) = (other.mass, other.stiffness, other.damping, other.initialVelocity, other.allowsOverdamping)
    }
}
open class CAKeyframeAnimation: CAPropertyAnimation, @unchecked Sendable {
    open var values: [Any]?
    open var path: CGPath?
    open var keyTimes: [NSNumber]?
    open var timingFunctions: [CAMediaTimingFunction]?
    open var calculationMode = CAAnimationCalculationMode.linear
    open var rotationMode: CAAnimationRotationMode?
    override func take(from other: CAAnimation) {
        super.take(from: other)
        guard let other = other as? CAKeyframeAnimation else { return }
        (values, path, keyTimes, timingFunctions) = (other.values, other.path, other.keyTimes, other.timingFunctions)
        (calculationMode, rotationMode) = (other.calculationMode, other.rotationMode)
    }
}
open class CAAnimationGroup: CAAnimation, @unchecked Sendable {
    open var animations: [CAAnimation]?
    override func take(from other: CAAnimation) {
        super.take(from: other)
        animations = (other as? CAAnimationGroup)?.animations
    }
}
open class CATransition: CAAnimation, @unchecked Sendable {
    open var type = CATransitionType.fade
    open var subtype: CATransitionSubtype?
    open var startProgress: Float = 0, endProgress: Float = 1
    override func take(from other: CAAnimation) {
        super.take(from: other)
        guard let other = other as? CATransition else { return }
        (type, subtype, startProgress, endProgress) = (other.type, other.subtype, other.startProgress, other.endProgress)
    }
}

/// Changes of layers never move by themselves here, so what is left is the block at the end.
public final class CATransaction: NSObject {
    private final class Level {
        var isDisabled = false, duration: CFTimeInterval = 0.25, end: TimeInterval = 0
        var timing: CAMediaTimingFunction?, completion: (() -> Void)?
    }
    private static let place = "vphone.CATransaction"
    private static var levels: [Level] {
        get { Thread.current.threadDictionary[place] as? [Level] ?? [] }
        set { Thread.current.threadDictionary[place] = newValue }
    }

    public class func begin() {
        let level = Level()
        if let outer = levels.last { (level.isDisabled, level.duration, level.timing) = (outer.isDisabled, outer.duration, outer.timing) }
        levels.append(level)
    }
    /// The block runs when the animations that were added in between are over.
    public class func commit() {
        guard let level = levels.popLast() else { return }
        levels.last.map { $0.end = max($0.end, level.end) }
        guard let completion = level.completion, level.end < .infinity else { return }
        nonisolated(unsafe) let run = completion
        DispatchQueue.main.asyncAfter(deadline: .now() + level.end) { run() }
    }
    public class func flush() {}
    public class func lock() {}
    public class func unlock() {}
    public class func animationDuration() -> CFTimeInterval { levels.last?.duration ?? 0.25 }
    public class func setAnimationDuration(_ duration: CFTimeInterval) { levels.last?.duration = duration }
    public class func animationTimingFunction() -> CAMediaTimingFunction? { levels.last?.timing }
    public class func setAnimationTimingFunction(_ function: CAMediaTimingFunction?) { levels.last?.timing = function }
    public class func disableActions() -> Bool { levels.last?.isDisabled ?? false }
    public class func setDisableActions(_ flag: Bool) { levels.last?.isDisabled = flag }
    public class func completionBlock() -> (() -> Void)? { levels.last?.completion }
    public class func setCompletionBlock(_ block: (() -> Void)?) { levels.last?.completion = block }
    public class func value(forKey key: String) -> Any? { key == kCATransactionDisableActions ? disableActions() : key == kCATransactionAnimationDuration ? animationDuration() : nil }
    public class func setValue(_ value: Any?, forKey key: String) {
        if key == kCATransactionDisableActions { setDisableActions(value as? Bool ?? (value as? NSNumber)?.boolValue ?? false) }
        if key == kCATransactionAnimationDuration { setAnimationDuration(value as? Double ?? (value as? NSNumber)?.doubleValue ?? 0.25) }
    }
    static func wait(_ length: TimeInterval) { levels.last.map { $0.end = max($0.end, length) } }
}
public let kCATransactionDisableActions = "disableActions", kCATransactionAnimationDuration = "animationDuration"
public let kCATransition = "transition", kCAOnOrderIn = "onOrderIn", kCAOnOrderOut = "onOrderOut"

/// The animations of one layer until they are over.
final class RunningAnimations {
    private var all: [(key: String, animation: CAAnimation)] = []
    var keys: [String]? { all.isEmpty ? nil : all.map(\.key) }
    subscript(key: String) -> CAAnimation? { all.last { $0.key == key }?.animation }

    func add(_ given: CAAnimation, forKey key: String?, on layer: CALayer) {
        let animation = given.copy() as! CAAnimation, key = key ?? "vphone.\(ObjectIdentifier(animation).hashValue)"
        remove(key)
        all.append((key, animation))
        onMain { SideEffects.reached("CALayer.add(_:forKey:)", "the layer shows its own values at once, without moving") }
        let length = max(0, animation.beginTime - ProcessInfo.processInfo.systemUptime) + animation.length
        CATransaction.wait(length)
        DispatchQueue.main.async { animation.delegate?.animationDidStart(animation) }
        guard length < .infinity else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + length) { [weak self, weak layer] in
            guard let self, layer != nil, let index = all.firstIndex(where: { $0.animation === animation }) else { return }
            if animation.isRemovedOnCompletion { all.remove(at: index) }
            animation.delegate?.animationDidStop(animation, finished: true)
        }
    }
    func remove(_ key: String) { end { $0 == key } }
    func removeAll() { end { _ in true } }
    private func end(_ fits: (String) -> Bool) {
        let gone = all.filter { fits($0.key) }
        all.removeAll { fits($0.key) }
        for (_, animation) in gone { DispatchQueue.main.async { animation.delegate?.animationDidStop(animation, finished: false) } }
    }
}
