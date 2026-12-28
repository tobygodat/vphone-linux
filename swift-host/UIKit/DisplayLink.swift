import Foundation

public struct CAFrameRateRange: Hashable, Sendable {
    public var minimum: Float, maximum: Float
    public var preferred: Float?
    public init(minimum: Float, maximum: Float, preferred: Float? = nil) { (self.minimum, self.maximum, self.preferred) = (minimum, maximum, preferred) }
    public init() { self.init(minimum: 0, maximum: 0, preferred: 0) }
    public static let `default` = Self()
}

/// Calls its target up to 60 times a second while the main loop runs, with the time of `CACurrentMediaTime()`. As on Apple, the
/// link keeps its target until it is invalid.
open class CADisplayLink: NSObject, @unchecked Sendable {
    private var tick: (() -> Void)?
    private var places: [(loop: RunLoop, mode: RunLoop.Mode)] = []
    private var timer: Timer?

    public init(target: Any, selector: Selector) {
        super.init()
        let target = target as AnyObject
        tick = { [unowned self] in selector.perform(on: target, with: self) }
    }
    deinit { timer?.invalidate() }

    public private(set) var timestamp: TimeInterval = 0
    public private(set) var targetTimestamp: TimeInterval = 0
    public let duration: TimeInterval = 1.0 / 60
    open var isPaused = false { didSet { if isPaused != oldValue { start() } } }
    /// Zero for as often as the screen can.
    open var preferredFramesPerSecond = 0 { didSet { if preferredFramesPerSecond != oldValue { start() } } }
    open var preferredFrameRateRange = CAFrameRateRange.default { didSet { if preferredFrameRateRange != oldValue { start() } } }

    /// Whole frames of the screen between two calls.
    private var interval: TimeInterval {
        let range = preferredFrameRateRange, asked = range.preferred ?? 0
        let rate = preferredFramesPerSecond > 0 ? Double(preferredFramesPerSecond) : Double(asked > 0 ? asked : range.maximum)
        return rate > 0 ? max(1, (60 / rate).rounded()) * duration : duration
    }

    open func add(to loop: RunLoop, forMode mode: RunLoop.Mode) {
        guard tick != nil, !places.contains(where: { $0.loop === loop && $0.mode == mode }) else { return }
        places.append((loop, mode))
        start()
    }
    open func remove(from loop: RunLoop, forMode mode: RunLoop.Mode) {
        places.removeAll { $0.loop === loop && $0.mode == mode }
        start()
    }
    open func invalidate() {
        (tick, places) = (nil, [])
        start()
    }

    private func start() {
        timer?.invalidate()
        timer = nil
        guard !isPaused, !places.isEmpty else { return }
        let interval = interval
        let timer = Timer(timeInterval: interval, repeats: true) { _ in
            self.timestamp = ProcessInfo.processInfo.systemUptime
            self.targetTimestamp = self.timestamp + interval
            self.tick?()
        }
        self.timer = timer
        for (loop, mode) in places { loop.add(timer, forMode: mode) }
    }
}
