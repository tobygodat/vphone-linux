import Foundation

@_spi(Checks) public enum CheckClock {
    public static let enabled = CommandLine.arguments.dropFirst().first != "--swift-host-live" && getenv("VPHONE_PREVIEW") == nil
    private static let clock = CombineClock.shared
    private static let epoch = (clock.dispatchNow.uptimeNanoseconds, ContinuousClock.now)

    public static var elapsed: Int {
        Int(clock.dispatchNow.uptimeNanoseconds - epoch.0)
    }

    public static var date: Date { enabled ? clock.dateNow : Date() }
    public static var dispatch: DispatchTime { enabled ? clock.dispatchNow : .now() }
    public static var continuous: ContinuousClock.Instant {
        enabled ? epoch.1.advanced(by: .nanoseconds(elapsed)) : .now
    }

    public static func sleep(for duration: Duration, tolerance: Duration?) async throws {
        guard enabled else { return try await Task.sleep(for: duration, tolerance: tolerance) }
        let (seconds, fraction) = max(duration, .zero).components
        let (whole, overflow) = seconds.multipliedReportingOverflow(by: 1_000_000_000)
        let nanos = overflow ? UInt64.max : UInt64(whole) + UInt64(fraction / 1_000_000_000)
        try await sleep(nanoseconds: nanos)
    }

    public static func sleep(nanoseconds: UInt64) async throws {
        guard enabled else { return try await Task.sleep(nanoseconds: nanoseconds) }
        try Task.checkCancellation()
        let stream = AsyncStream<Void> { continuation in
            let token = clock.schedule(at: dispatch + .nanoseconds(Int(clamping: nanoseconds))) { continuation.finish() }
            continuation.onTermination = { _ in token.cancel() }
        }
        for await _ in stream {}
        try Task.checkCancellation()
    }

    public static func after(_ deadline: DispatchTime, on queue: DispatchQueue, item: DispatchWorkItem) {
        guard enabled else { return queue.asyncAfter(deadline: deadline, execute: item) }
        _ = clock.schedule(at: deadline) { queue.async(execute: item) }
    }

    @available(*, noasync)
    public static func timer(_ interval: TimeInterval, repeats: Bool, block: @Sendable @escaping (Timer) -> Void) -> Timer {
        guard enabled && Thread.isMainThread else {
            return Timer.scheduledTimer(withTimeInterval: interval, repeats: repeats, block: block)
        }
        let timer = Timer(fire: date.addingTimeInterval(interval), interval: interval, repeats: repeats, block: block)
        schedule(timer, on: .main, mode: .default)
        return timer
    }

    public static func schedule(_ timer: Timer, on loop: RunLoop, mode: RunLoop.Mode) {
        guard enabled, loop === RunLoop.main, mode == .default || mode == .common else {
            return loop.add(timer, forMode: mode)
        }
        _ = clock.schedule(at: timer.fireDate) {
            guard timer.isValid else { return }
            timer.fire()
            if timer.isValid {
                timer.fireDate = date.addingTimeInterval(max(0.0001, timer.timeInterval))
                schedule(timer, on: loop, mode: mode)
            }
        }
    }
}
