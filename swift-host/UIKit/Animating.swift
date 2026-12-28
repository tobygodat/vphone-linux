@_spi(Resources) import SwiftUI

extension UIView {
    public struct AnimationOptions: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let layoutSubviews = Self(rawValue: 1), allowUserInteraction = Self(rawValue: 2), beginFromCurrentState = Self(rawValue: 4)
        public static let `repeat` = Self(rawValue: 8), autoreverse = Self(rawValue: 16), overrideInheritedDuration = Self(rawValue: 32)
        public static let overrideInheritedCurve = Self(rawValue: 64), allowAnimatedContent = Self(rawValue: 128)
        public static let showHideTransitionViews = Self(rawValue: 256), overrideInheritedOptions = Self(rawValue: 512)
        public static let curveEaseInOut = Self([]), curveEaseIn = Self(rawValue: 1 << 16), curveEaseOut = Self(rawValue: 2 << 16)
        public static let curveLinear = Self(rawValue: 3 << 16)
        public static let transitionFlipFromLeft = Self(rawValue: 1 << 20), transitionFlipFromRight = Self(rawValue: 2 << 20)
        public static let transitionCurlUp = Self(rawValue: 3 << 20), transitionCurlDown = Self(rawValue: 4 << 20)
        public static let transitionCrossDissolve = Self(rawValue: 5 << 20)
        public static let transitionFlipFromTop = Self(rawValue: 6 << 20), transitionFlipFromBottom = Self(rawValue: 7 << 20)

        fileprivate func animation(_ duration: TimeInterval) -> Animation {
            let once: Animation = switch rawValue >> 16 & 3 {
            case 1: .easeIn(duration: duration)
            case 2: .easeOut(duration: duration)
            case 3: .linear(duration: duration)
            default: .easeInOut(duration: duration)
            }
            return contains(.repeat) ? once.repeatForever(autoreverses: contains(.autoreverse)) : once
        }
    }

    /// Whether animations of UIKit views move. SwiftUI's own always do, as on an iPhone.
    public class func setAnimationsEnabled(_ enabled: Bool) { moves = enabled }
    public class var areAnimationsEnabled: Bool { moves }
    private static var moves = true

    /// Moves what the views show by themselves, such as their alpha and frame, as `withAnimation` does.
    private static func animate(_ animation: Animation, after delay: TimeInterval, for duration: TimeInterval, _ animations: () -> Void,
                                _ completion: ((Bool) -> Void)?) {
        withAnimation(areAnimationsEnabled && duration + delay > 0 ? animation.delay(delay) : nil) {
            Hosted.willChange()
            let outer = isAnimating
            isAnimating = true
            animations()
            isAnimating = outer
        }
        guard let completion else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, delay + duration)) { completion(true) }
    }

    public class func animate(withDuration duration: TimeInterval, delay: TimeInterval, options: AnimationOptions = [],
                              animations: @escaping () -> Void, completion: ((Bool) -> Void)? = nil) {
        animate(options.animation(duration), after: delay, for: duration, animations, completion)
    }
    public class func animate(withDuration duration: TimeInterval, animations: @escaping () -> Void, completion: ((Bool) -> Void)? = nil) {
        animate(withDuration: duration, delay: 0, animations: animations, completion: completion)
    }
    public class func animate(withDuration duration: TimeInterval, delay: TimeInterval, usingSpringWithDamping damping: CGFloat,
                              initialSpringVelocity velocity: CGFloat, options: AnimationOptions = [], animations: @escaping () -> Void,
                              completion: ((Bool) -> Void)? = nil) {
        // The spring is still, to a thousandth, when the duration is over.
        let damping = min(1, max(0.05, Double(damping)))
        animate(.spring(response: duration * 2 * .pi * damping / 6.9, dampingFraction: damping), after: delay, for: duration, animations, completion)
    }
    public class func animate(springDuration duration: TimeInterval = 0.5, bounce: CGFloat = 0, initialSpringVelocity: CGFloat = 0, delay: TimeInterval = 0,
                              options: AnimationOptions = [], animations: () -> Void, completion: ((Bool) -> Void)? = nil) {
        animate(.spring(duration: duration, bounce: Double(bounce)), after: delay, for: duration, animations, completion)
    }
    public class func transition(with view: UIView, duration: TimeInterval, options: AnimationOptions = [], animations: (() -> Void)?,
                                 completion: ((Bool) -> Void)? = nil) {
        animate(options.animation(duration), after: 0, for: duration, animations ?? {}, completion)
    }
    public class func performWithoutAnimation(_ actions: () -> Void) {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction, actions)
    }
}
