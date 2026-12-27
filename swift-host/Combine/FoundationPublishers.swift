import Foundation

extension JSONDecoder: TopLevelDecoder {}
extension JSONEncoder: TopLevelEncoder {}
extension PropertyListDecoder: TopLevelDecoder {}
extension PropertyListEncoder: TopLevelEncoder {}

extension Timer {
    public static func publish(
        every interval: TimeInterval, tolerance: TimeInterval? = nil, on runLoop: RunLoop, in mode: RunLoop.Mode,
        options: RunLoop.SchedulerOptions? = nil
    ) -> TimerPublisher {
        // Apple's publisher reports no tolerance here either.
        TimerPublisher(interval: interval, runLoop: runLoop, mode: mode, options: options)
    }

    public final class TimerPublisher: ConnectablePublisher {
        public typealias Output = Date
        public typealias Failure = Never
        public let interval: TimeInterval
        public let tolerance: TimeInterval?
        public let runLoop: RunLoop
        public let mode: RunLoop.Mode
        public let options: RunLoop.SchedulerOptions?
        private let ticks = PassthroughSubject<Date, Never>()

        public init(interval: TimeInterval, tolerance: TimeInterval? = nil, runLoop: RunLoop, mode: RunLoop.Mode,
                    options: RunLoop.SchedulerOptions? = nil) {
            self.interval = interval
            self.tolerance = tolerance
            self.runLoop = runLoop
            self.mode = mode
            self.options = options
        }
        public func receive<S: Subscriber>(subscriber: S) where S.Failure == Never, S.Input == Date {
            ticks.receive(subscriber: subscriber)
        }
        public func connect() -> any Cancellable {
            let step = RunLoop.SchedulerTimeType.Stride(interval)
            return runLoop.schedule(after: runLoop.now.advanced(by: step), interval: step) { [runLoop, ticks] in
                ticks.send(runLoop.now.date)
            }
        }
    }
}

/// One observer per center and name. Foundation calls its observers in no fixed order, and this keeps
/// Combine subscribers in the order they subscribed.
private final class NotificationHub: @unchecked Sendable {
    private struct Key: Hashable {
        let center: ObjectIdentifier
        let name: Notification.Name
    }
    private struct Entry {
        let hub: NotificationHub
        var users: Int
    }
    private static let lock = NSRecursiveLock()
    nonisolated(unsafe) private static var entries: [Key: Entry] = [:]

    let posts = PassthroughSubject<Notification, Never>()
    private let center: NotificationCenter
    private var token: (any NSObjectProtocol)?

    private init(_ center: NotificationCenter, _ name: Notification.Name) {
        self.center = center
        token = center.addObserver(forName: name, object: nil, queue: nil) { [unowned self] in posts.send($0) }
    }

    static func join(_ center: NotificationCenter, _ name: Notification.Name) -> (NotificationHub, () -> Void) {
        let key = Key(center: ObjectIdentifier(center), name: name)
        return lock.withLock {
            var entry = entries[key] ?? Entry(hub: NotificationHub(center, name), users: 0)
            entry.users += 1
            entries[key] = entry
            let token = AnyCancellable {
                lock.withLock {
                    guard var entry = entries[key] else { return }
                    entry.users -= 1
                    entries[key] = entry.users > 0 ? entry : nil
                    if entry.users == 0, let token = entry.hub.token { center.removeObserver(token) }
                }
            }
            return (entry.hub, token.cancel)
        }
    }
}

extension NotificationCenter {
    public func publisher(for name: Notification.Name, object: AnyObject? = nil) -> NotificationCenter.Publisher {
        Publisher(center: self, name: name, object: object)
    }

    public struct Publisher: Combine.Publisher {
        public typealias Output = Notification
        public typealias Failure = Never
        public let center: NotificationCenter
        public let name: Notification.Name
        public let object: AnyObject?
        public init(center: NotificationCenter, name: Notification.Name, object: AnyObject? = nil) {
            self.center = center
            self.name = name
            self.object = object
        }
        public func receive<S: Subscriber>(subscriber: S) where S.Failure == Never, S.Input == Notification {
            let object = object
            let (hub, leave) = NotificationHub.join(center, name)
            hub.posts.filter { object == nil || $0.object as AnyObject? === object }
                .handleEvents(receiveCancel: leave).receive(subscriber: subscriber)
        }
    }
}

extension NotificationCenter.Publisher: Equatable {
    public static func == (a: Self, b: Self) -> Bool { a.center === b.center && a.name == b.name && a.object === b.object }
}
