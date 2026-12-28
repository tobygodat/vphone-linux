@_spi(Checks) import Combine
import Foundation

extension Task where Success == Never, Failure == Never {
    nonisolated static func sleep(for duration: Duration, tolerance: Duration? = nil, clock: ContinuousClock = .continuous) async throws {
        try await CheckClock.sleep(for: duration, tolerance: tolerance)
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
}

extension Timer {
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

extension ContinuousClock {
    nonisolated static var now: Instant { CheckClock.continuous }
    nonisolated var now: Instant { CheckClock.continuous }
}

extension ContinuousClock.Instant {
    nonisolated static var now: Self { CheckClock.continuous }
}
