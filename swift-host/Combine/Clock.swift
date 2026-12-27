import Foundation

/// Time for Combine's schedulers. It stands still except while the host waits in `eventually`, so how long
/// a check takes to run never decides whether a debounce or a timer fires. Work due during a wait runs in
/// order of its due time, then the order it was scheduled, and reads that due time as now.
public final class CombineClock: @unchecked Sendable {
    public static let shared = CombineClock()

    private struct Item {
        let due: Int
        let interval: Int?
        let token: Token
        let action: () -> Void
    }

    final class Token: Cancellable, @unchecked Sendable {
        fileprivate var cancelled = false
        func cancel() { CombineClock.shared.lock.withLock { cancelled = true } }
    }

    private let lock = NSRecursiveLock()
    private var items: [Item] = []
    private var stopped = 0
    private var started: UInt64?
    private var firing: Int?
    private let uptime = DispatchTime.now().uptimeNanoseconds
    /// A multiple of 1/64 second, so that converting a date back to an offset is exact to the microsecond.
    private let date = Date(timeIntervalSinceReferenceDate: (Date().timeIntervalSinceReferenceDate * 64).rounded(.down) / 64)

    /// Nanoseconds since the clock was made.
    private var offset: Int {
        lock.withLock {
            firing ?? stopped + (started.map { Int(DispatchTime.now().uptimeNanoseconds - $0) } ?? 0)
        }
    }

    var dispatchNow: DispatchTime { DispatchTime(uptimeNanoseconds: uptime + UInt64(offset)) }
    var dateNow: Date { date.addingTimeInterval((Double(offset) / 1000).rounded(.down) / 1_000_000) }

    func schedule(at time: DispatchTime, every interval: Int? = nil, _ action: @escaping () -> Void) -> Token {
        schedule(due: time.uptimeNanoseconds > uptime ? Int(clamping: time.uptimeNanoseconds - uptime) : 0, interval, action)
    }
    func schedule(at time: Date, every interval: TimeInterval? = nil, _ action: @escaping () -> Void) -> Token {
        let microseconds = (time.timeIntervalSince(date) * 1_000_000).rounded()
        return schedule(due: Int(max(0, min(microseconds, 9e15))) * 1000, interval.map { Int(min($0, 9e9) * 1e9) }, action)
    }
    private func schedule(due: Int, _ interval: Int?, _ action: @escaping () -> Void) -> Token {
        let token = Token()
        lock.withLock {
            insert(Item(due: max(due, offset), interval: interval.map { max($0, 100_000) }, token: token, action: action))
        }
        return token
    }
    private func insert(_ item: Item) {
        items.insert(item, at: items.firstIndex { $0.due > item.due } ?? items.endIndex)
    }

    // MARK: Host

    /// Starts the clock and returns the offset at which a wait of this many milliseconds ends.
    public func start(milliseconds: Int) -> Int {
        lock.withLock {
            started = DispatchTime.now().uptimeNanoseconds
            return stopped + milliseconds * 1_000_000
        }
    }

    /// Stops the clock where the last work ran, or where it is now if other work has run since.
    public func stop(at instant: Int? = nil) {
        lock.withLock {
            stopped = max(stopped, instant ?? offset)
            started = nil
        }
    }

    /// Seconds until the next scheduled work, or nil when there is none before the deadline.
    public func wait(before deadline: Int) -> TimeInterval? {
        lock.withLock { next(before: deadline).map { max(0, Double($0 - offset) / 1e9) } }
    }

    /// The offset of the next scheduled work, or nil when there is none before the deadline.
    public func next(before deadline: Int) -> Int? {
        lock.withLock {
            items.removeAll { $0.token.cancelled }
            guard let next = items.first, next.due <= deadline else { return nil }
            return next.due
        }
    }

    /// Runs the work at the next due time, then `settle` while the clock still reads that time, and returns it.
    public func fire(settle: () -> Void) -> Int? {
        let (instant, group): (Int?, [Item]) = lock.withLock {
            guard let instant = items.first?.due else { return (nil, []) }
            let group = items.prefix { $0.due == instant }
            items.removeFirst(group.count)
            for item in group {
                guard let interval = item.interval else { continue }
                insert(Item(due: instant + interval, interval: interval, token: item.token, action: item.action))
            }
            firing = instant
            return (instant, Array(group))
        }
        for item in group where !lock.withLock({ item.token.cancelled }) { item.action() }
        settle()
        lock.withLock { firing = nil }
        return instant
    }
}

struct Work: @unchecked Sendable {
    let run: () -> Void
    init(_ run: @escaping () -> Void) { self.run = run }
}
