@_spi(Resources) import SwiftUI

/// The host sends no touches to UIKit. An app's own recognizer or view can read what these hold, but never gets one.
@preconcurrency @MainActor open class UITouch: NSObject {
    public enum Phase: Int, Sendable { case began, moved, stationary, ended, cancelled, regionEntered, regionMoved, regionExited }
    public enum TouchType: Int, Sendable { case direct, indirect, pencil, indirectPointer; public static let stylus = Self.pencil }
    public let phase = Phase.began
    public let type = TouchType.direct
    public let tapCount = 1
    public let timestamp: TimeInterval = 0
    public let force: CGFloat = 0, maximumPossibleForce: CGFloat = 0
    public private(set) weak var view: UIView?
    public private(set) weak var window: UIWindow?
    open func location(in view: UIView?) -> CGPoint { .zero }
    open func previousLocation(in view: UIView?) -> CGPoint { .zero }
}

@preconcurrency @MainActor public protocol UIGestureRecognizerDelegate: AnyObject {
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRequireFailureOf otherGestureRecognizer: UIGestureRecognizer) -> Bool
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool
}
extension UIGestureRecognizerDelegate {
    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool { true }
    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRequireFailureOf otherGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool { true }
}

/// Taps and long presses with one finger work. The others can be added to a view, but nothing moves them.
@preconcurrency @MainActor open class UIGestureRecognizer: NSObject {
    public enum State: Int, Sendable { case possible, began, changed, ended, cancelled, failed; public static let recognized = Self.ended }

    open var state = State.possible
    open weak var delegate: (any UIGestureRecognizerDelegate)?
    open var isEnabled = true { didSet { view?.changed() } }
    open var cancelsTouchesInView = true, delaysTouchesBegan = false, delaysTouchesEnded = true, requiresExclusiveTouchType = true
    open var allowedTouchTypes: [NSNumber] = []
    open var name: String?
    public internal(set) weak var view: UIView?
    open var numberOfTouches: Int { state == .possible ? 0 : 1 }
    private var actions: [(target: () -> AnyObject?, action: Selector)] = []

    public init(target: Any?, action: Selector?) {
        super.init()
        if let target, let action { addTarget(target, action: action) }
    }
    public convenience override init() { self.init(target: nil, action: nil) }

    open func addTarget(_ target: Any, action: Selector) {
        let target = target as AnyObject
        actions.append(({ [weak target] in target }, action))
    }
    open func removeTarget(_ target: Any?, action: Selector?) {
        // As in UIControl, two #selector of the same method are two values.
        actions.removeAll { entry in (target == nil || entry.target() === target.map { $0 as AnyObject }) && (action == nil || entry.action == action) }
    }
    open func require(toFail other: UIGestureRecognizer) {}
    /// The middle of the view, because the host doesn't know where a finger is.
    open func location(in view: UIView?) -> CGPoint { (view ?? self.view).map { CGPoint(x: $0.bounds.midX, y: $0.bounds.midY) } ?? .zero }
    open func location(ofTouch touch: Int, in view: UIView?) -> CGPoint { location(in: view) }
    open func reset() {}
    open func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {}
    open func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {}
    open func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {}
    open func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {}

    /// The view with this gesture on it. Nil if the host can't make the gesture.
    func attached(to shown: Group) -> Group? { nil }

    final func send(_ states: [State]) {
        guard isEnabled, delegate?.gestureRecognizerShouldBegin(self) != false else { return }
        for state in states {
            self.state = state
            for entry in actions { if let target = entry.target() { entry.action.perform(on: target, with: self) } }
        }
        state = .possible
    }
}

open class UITapGestureRecognizer: UIGestureRecognizer {
    open var numberOfTapsRequired = 1, numberOfTouchesRequired = 1
    override func attached(to shown: Group) -> Group? {
        guard numberOfTouchesRequired == 1 else { return nil }
        return Group(any: shown.onTapGesture(count: numberOfTapsRequired) { [weak self] in self?.send([.ended]) })
    }
}
open class UILongPressGestureRecognizer: UIGestureRecognizer {
    open var minimumPressDuration: TimeInterval = 0.5
    open var numberOfTapsRequired = 0, numberOfTouchesRequired = 1
    open var allowableMovement: CGFloat = 10
    override func attached(to shown: Group) -> Group? {
        guard numberOfTouchesRequired == 1, numberOfTapsRequired == 0 else { return nil }
        return Group(any: shown.onLongPressGesture(minimumDuration: minimumPressDuration) { [weak self] in self?.send([.began, .ended]) })
    }
}
open class UIPanGestureRecognizer: UIGestureRecognizer {
    open var minimumNumberOfTouches = 1, maximumNumberOfTouches = Int.max
    private var moved = CGPoint.zero
    open func translation(in view: UIView?) -> CGPoint { moved }
    open func setTranslation(_ translation: CGPoint, in view: UIView?) { moved = translation }
    open func velocity(in view: UIView?) -> CGPoint { .zero }
}
open class UIPinchGestureRecognizer: UIGestureRecognizer {
    open var scale: CGFloat = 1
    public let velocity: CGFloat = 0
}
open class UIRotationGestureRecognizer: UIGestureRecognizer {
    open var rotation: CGFloat = 0
    public let velocity: CGFloat = 0
}
open class UISwipeGestureRecognizer: UIGestureRecognizer {
    public struct Direction: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let right = Self(rawValue: 1), left = Self(rawValue: 2), up = Self(rawValue: 4), down = Self(rawValue: 8)
    }
    open var direction = Direction.right
    open var numberOfTouchesRequired = 1
}
open class UIHoverGestureRecognizer: UIGestureRecognizer {}

extension UIView {
    public var gestureRecognizers: [UIGestureRecognizer]? {
        get { (recognizers as? Recognizers).flatMap { $0.all.isEmpty ? nil : $0.all } }
        set {
            for old in gestureRecognizers ?? [] { removeGestureRecognizer(old) }
            for new in newValue ?? [] { addGestureRecognizer(new) }
        }
    }
    public func addGestureRecognizer(_ recognizer: UIGestureRecognizer) {
        recognizer.view?.removeGestureRecognizer(recognizer)
        let list = recognizers as? Recognizers ?? Recognizers()
        list.all.append(recognizer)
        (recognizers, recognizer.view) = (list, self)
        changed()
    }
    public func removeGestureRecognizer(_ recognizer: UIGestureRecognizer) {
        guard recognizer.view === self else { return }
        (recognizers as? Recognizers)?.all.removeAll { $0 === recognizer }
        recognizer.view = nil
        changed()
    }
}

final class Recognizers: ViewGestures {
    var all: [UIGestureRecognizer] = []
    override func attached(to shown: Group) -> Group {
        all.filter(\.isEnabled).reduce(shown) { shown, recognizer in
            if let with = recognizer.attached(to: shown) { return with }
            SideEffects.reached("\(type(of: recognizer))", "no gesture reaches it")
            return shown
        }
    }
}
