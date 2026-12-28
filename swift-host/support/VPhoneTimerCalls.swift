@_spi(Checks) import Combine
import Foundation

extension Task where Success == Never, Failure == Never {
    nonisolated static func sleep<C: Clock>(for duration: C.Duration, tolerance: C.Duration? = nil, clock: C = .continuous) async throws {
        if CheckClock.enabled, clock is ContinuousClock || clock is SuspendingClock, let span = duration as? Duration {
            return try await CheckClock.sleep(for: span)
        }
        try await clock.sleep(for: duration, tolerance: tolerance)
    }

    nonisolated static func sleep<C: Clock>(until deadline: C.Instant, tolerance: C.Duration? = nil, clock: C = .continuous) async throws {
        if CheckClock.enabled {
            if clock is ContinuousClock, let end = deadline as? ContinuousClock.Instant {
                return try await CheckClock.sleep(for: CheckClock.continuous.duration(to: end))
            }
            if clock is SuspendingClock, let end = deadline as? SuspendingClock.Instant {
                return try await CheckClock.sleep(for: CheckClock.suspending.duration(to: end))
            }
        }
        try await clock.sleep(until: deadline, tolerance: tolerance)
    }

    nonisolated static func sleep(nanoseconds: UInt64) async throws {
        try await CheckClock.sleep(nanoseconds: nanoseconds)
    }
}

extension DispatchQueue {
    nonisolated func asyncAfter(deadline: DispatchTime, qos: DispatchQoS = .unspecified, flags: DispatchWorkItemFlags = [],
                                execute work: @escaping @Sendable @convention(block) () -> Void) {
        CheckClock.after(deadline, on: self, item: DispatchWorkItem(qos: qos, flags: flags, block: work))
    }

    nonisolated func asyncAfter(deadline: DispatchTime, execute work: DispatchWorkItem) {
        CheckClock.after(deadline, on: self, item: work)
    }

    nonisolated func asyncAfter(wallDeadline: DispatchWallTime, qos: DispatchQoS = .unspecified, flags: DispatchWorkItemFlags = [],
                                execute work: @escaping @Sendable @convention(block) () -> Void) {
        CheckClock.after(wallDeadline, on: self, item: DispatchWorkItem(qos: qos, flags: flags, block: work))
    }

    nonisolated func asyncAfter(wallDeadline: DispatchWallTime, execute work: DispatchWorkItem) {
        CheckClock.after(wallDeadline, on: self, item: work)
    }
}

extension Timer {
    nonisolated convenience init(timeInterval interval: TimeInterval, repeats: Bool,
                                 block: @Sendable @escaping (Timer) -> Void) {
        self.init(fire: CheckClock.date, interval: interval, repeats: repeats, block: block)
    }

    @available(*, noasync)
    nonisolated static func scheduledTimer(withTimeInterval interval: TimeInterval, repeats: Bool,
                                           block: @Sendable @escaping (Timer) -> Void) -> Timer {
        CheckClock.timer(interval, repeats: repeats, block: block)
    }
}

extension RunLoop {
    nonisolated func add(_ timer: Timer, forMode mode: RunLoop.Mode) {
        CheckClock.schedule(timer, on: self, mode: mode)
    }
}

extension Date {
    nonisolated init() { self = CheckClock.date }
    nonisolated static var now: Self { CheckClock.date }
    nonisolated init(timeIntervalSinceNow interval: TimeInterval) { self = CheckClock.date.addingTimeInterval(interval) }
    nonisolated var timeIntervalSinceNow: TimeInterval { timeIntervalSince(CheckClock.date) }
}

extension DispatchTime {
    nonisolated static func now() -> Self { CheckClock.dispatch }
}

extension DispatchWallTime {
    nonisolated static func now() -> Self { CheckClock.wall }
}

extension ContinuousClock {
    nonisolated static var now: Instant { CheckClock.continuous }
    nonisolated var now: Instant { CheckClock.continuous }
}

extension ContinuousClock.Instant {
    nonisolated static var now: Self { CheckClock.continuous }
}

extension SuspendingClock {
    nonisolated static var now: Instant { CheckClock.suspending }
    nonisolated var now: Instant { CheckClock.suspending }
}

extension SuspendingClock.Instant {
    nonisolated static var now: Self { CheckClock.suspending }
}
