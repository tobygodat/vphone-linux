import Foundation

public struct CAFrameRateRange: Equatable, Sendable {
    public var minimum: Float, maximum: Float, preferred: Float?
    public init(minimum: Float, maximum: Float, preferred: Float? = nil) { (self.minimum, self.maximum, self.preferred) = (minimum, maximum, preferred) }
    public static let `default` = Self(minimum: 0, maximum: 0, preferred: 0)
}

/// Calls a method up to 60 times a second, by a timer. The host's screen has no refresh of its own.
open class CADisplayLink: NSObject, @unchecked Sendable {
    private var target: AnyObject?
    private let selector: Selector
    private var places: [(loop: RunLoop, mode: RunLoop.Mode)] = []
    private var timer: Timer?
    private var isValid = true

    public init(target: Any, selector: Selector) { (self.target, self.selector) = (target as AnyObject, selector) }

    public private(set) var timestamp: CFTimeInterval = 0
    public var targetTimestamp: CFTimeInterval { timestamp + interval }
    public let duration: CFTimeInterval = 1 / 60
    open var isPaused = false { didSet { if isPaused != oldValue { restart() } } }
    open var preferredFramesPerSecond = 0 { didSet { if preferredFramesPerSecond != oldValue { restart() } } }
    open var preferredFrameRateRange = CAFrameRateRange.default { didSet { if preferredFrameRateRange != oldValue { restart() } } }

    /// Whole refreshes of a screen with 60 a second.
    private var interval: TimeInterval {
        let range = preferredFrameRateRange, wanted = range.preferred ?? 0
        let rate = wanted > 0 ? Double(wanted) : range.maximum > 0 ? Double(range.maximum) : preferredFramesPerSecond > 0 ? Double(preferredFramesPerSecond) : 60
        return max(1, (60 / rate).rounded()) / 60
    }

    open func add(to loop: RunLoop, forMode mode: RunLoop.Mode) {
        guard isValid else { return }
        places.append((loop, mode))
        restart()
    }
    open func remove(from loop: RunLoop, forMode mode: RunLoop.Mode) {
        places.removeAll { $0.loop === loop && $0.mode == mode }
        restart()
    }
    open func invalidate() {
        isValid = false
        places = []
        restart()
        target = nil
    }

    private func restart() {
        timer?.invalidate()
        timer = nil
        guard !isPaused, !places.isEmpty else { return }
        let timer = Timer(timeInterval: interval, repeats: true) { [self] _ in
            guard let target else { return }
            timestamp = ProcessInfo.processInfo.systemUptime
            selector.perform(on: target, with: self)
        }
        for place in places { place.loop.add(timer, forMode: place.mode) }
        self.timer = timer
    }
}
