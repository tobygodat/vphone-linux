import Foundation

@_silgen_name("swift_host_rest") private func drainTasks() -> Int32

@_spi(Checks) public enum CheckClock {
    public static let enabled = CommandLine.arguments.dropFirst().first != "--swift-host-live" && getenv("VPHONE_PREVIEW") == nil
    private static let clock = CombineClock.shared
    private static let origin = (uptime: clock.dispatchNow.uptimeNanoseconds, continuous: ContinuousClock.now,
                                 suspending: SuspendingClock.now, wall: DispatchWallTime.now())

    public static var elapsed: Int {
        Int(clock.dispatchNow.uptimeNanoseconds - origin.uptime)
    }

    public static var date: Date { enabled ? clock.dateNow : Date() }
    public static var dispatch: DispatchTime { enabled ? clock.dispatchNow : .now() }
    public static var continuous: ContinuousClock.Instant {
        enabled ? origin.continuous.advanced(by: .nanoseconds(elapsed)) : .now
    }
    public static var suspending: SuspendingClock.Instant {
        enabled ? origin.suspending.advanced(by: .nanoseconds(elapsed)) : .now
    }
    public static var wall: DispatchWallTime { enabled ? origin.wall + .nanoseconds(elapsed) : .now() }

    public static func sleep(for duration: Duration) async throws {
        let (seconds, fraction) = max(duration, .zero).components
        let (whole, overflow) = seconds.multipliedReportingOverflow(by: 1_000_000_000)
        let nanos = overflow ? UInt64.max : UInt64(whole) + UInt64(fraction / 1_000_000_000)
        try await sleep(nanoseconds: nanos)
    }

    public static func sleep(nanoseconds: UInt64) async throws {
        guard enabled else { return try await Task.sleep(nanoseconds: nanoseconds) }
        try Task.checkCancellation()
        let stream = AsyncStream<Void> { continuation in
            let token = clock.schedule(at: dispatch + .nanoseconds(Int(clamping: nanoseconds))) {
                continuation.finish()
                _ = drainTasks()
            }
            continuation.onTermination = { _ in token.cancel() }
        }
        for await _ in stream {}
        try Task.checkCancellation()
    }

    public static func after(_ deadline: DispatchTime, on queue: DispatchQueue, item: DispatchWorkItem) {
        guard enabled else { return queue.asyncAfter(deadline: deadline, execute: item) }
        _ = clock.schedule(at: deadline) {
            queue.async(execute: item)
            _ = drainTasks()
        }
    }

    public static func after(_ deadline: DispatchWallTime, on queue: DispatchQueue, item: DispatchWorkItem) {
        guard enabled else { return queue.asyncAfter(wallDeadline: deadline, execute: item) }
        if deadline == .distantFuture { return after(DispatchTime.distantFuture, on: queue, item: item) }
        let now = wall
        let nanos = deadline > now ? now.rawValue - deadline.rawValue : 0
        after(dispatch + .nanoseconds(Int(clamping: nanos)), on: queue, item: item)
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
        timers.withLock {
            if !registered.contains(where: { $0.timer === timer }) { registered.append(Firing(timer)) }
        }
    }

    private final class Firing {
        let timer: Timer
        let due: Date
        let token: CombineClock.Token

        init(_ timer: Timer) {
            self.timer = timer
            let due = timer.fireDate
            self.due = due
            token = clock.schedule(at: due) {
                guard timer.isValid, timer.fireDate == due else { return }
                timer.fire()
                if timer.isValid, timer.fireDate == due {
                    timer.fireDate = date.addingTimeInterval(max(0.0001, timer.timeInterval))
                }
            }
        }
    }

    private static let timers = NSRecursiveLock()
    nonisolated(unsafe) private static var registered: [Firing] = []

    public static func next() -> Int? {
        timers.withLock {
            registered.removeAll { firing in
                guard !firing.timer.isValid else { return false }
                firing.token.cancel()
                return true
            }
            for i in registered.indices where registered[i].timer.fireDate != registered[i].due {
                let firing = registered[i]
                firing.token.cancel()
                registered[i] = Firing(firing.timer)
            }
        }
        return clock.next(before: .max)
    }
}
