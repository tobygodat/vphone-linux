import Foundation

public struct CAMediaTimingFunctionName: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let linear = Self(rawValue: "linear"), `default` = Self(rawValue: "default")
    public static let easeIn = Self(rawValue: "easeIn"), easeOut = Self(rawValue: "easeOut"), easeInEaseOut = Self(rawValue: "easeInEaseOut")
}

/// The curve of an animation, from (0, 0) to (1, 1).
open class CAMediaTimingFunction: NSObject, @unchecked Sendable {
    private let points: [(Float, Float)]
    public init(controlPoints x1: Float, _ y1: Float, _ x2: Float, _ y2: Float) { points = [(0, 0), (x1, y1), (x2, y2), (1, 1)] }
    public convenience init(name: CAMediaTimingFunctionName) {
        switch name {
        case .linear: self.init(controlPoints: 0, 0, 1, 1)
        case .easeIn: self.init(controlPoints: 0.42, 0, 1, 1)
        case .easeOut: self.init(controlPoints: 0, 0, 0.58, 1)
        case .easeInEaseOut: self.init(controlPoints: 0.42, 0, 0.58, 1)
        default: self.init(controlPoints: 0.25, 0.1, 0.25, 1)
        }
    }
    open func getControlPoint(at index: Int, values: UnsafeMutablePointer<Float>) { (values[0], values[1]) = points[index] }
}

/// Groups changes to layers. A layer here never animates a change by itself, so every change shows at once, as with
/// `setDisableActions(true)`, and the rest of what a transaction holds is only kept.
open class CATransaction: NSObject {
    private struct Values {
        var duration: TimeInterval = 0.25
        var curve: CAMediaTimingFunction?
        var isStill = false
        var completion: (() -> Void)?
    }
    private static let lock = NSRecursiveLock()
    private nonisolated(unsafe) static var open: [Values] = [Values()]
    private static func change(_ body: (inout Values) -> Void) { lock.withLock { body(&open[open.count - 1]) } }
    private static func read<Value>(_ body: (Values) -> Value) -> Value { lock.withLock { body(open[open.count - 1]) } }

    /// A transaction starts with what the one around it holds, but not with its completion.
    public class func begin() {
        lock.withLock {
            var values = open[open.count - 1]
            values.completion = nil
            open.append(values)
        }
    }
    /// Nothing moves, so the completion comes as soon as the app's own code is done.
    public class func commit() {
        let ended = lock.withLock { open.count > 1 ? open.removeLast() : nil }
        if let completion = ended?.completion { later(completion) }
    }
    public class func flush() {}

    public class func animationDuration() -> TimeInterval { read(\.duration) }
    public class func setAnimationDuration(_ duration: TimeInterval) { change { $0.duration = duration } }
    public class func animationTimingFunction() -> CAMediaTimingFunction? { read(\.curve) }
    public class func setAnimationTimingFunction(_ function: CAMediaTimingFunction?) { change { $0.curve = function } }
    public class func disableActions() -> Bool { read(\.isStill) }
    public class func setDisableActions(_ flag: Bool) { change { $0.isStill = flag } }
    public class func completionBlock() -> (() -> Void)? { read(\.completion) }
    /// Outside of `begin` and `commit`, the block belongs to the changes of this turn of the main loop.
    public class func setCompletionBlock(_ block: (() -> Void)?) {
        if let block, lock.withLock({ open.count == 1 }) { later(block) } else { change { $0.completion = block } }
    }

    private static func later(_ block: @escaping () -> Void) {
        nonisolated(unsafe) let block = block
        DispatchQueue.main.async { block() }
    }
}
