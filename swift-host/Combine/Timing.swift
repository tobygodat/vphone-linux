// Schedulers and the operators that use them.

public protocol SchedulerTimeIntervalConvertible {
    static func seconds(_ s: Int) -> Self
    static func seconds(_ s: Double) -> Self
    static func milliseconds(_ ms: Int) -> Self
    static func microseconds(_ us: Int) -> Self
    static func nanoseconds(_ ns: Int) -> Self
}

public protocol Scheduler<SchedulerTimeType> {
    associatedtype SchedulerTimeType: Strideable where SchedulerTimeType.Stride: SchedulerTimeIntervalConvertible
    associatedtype SchedulerOptions
    var now: SchedulerTimeType { get }
    var minimumTolerance: SchedulerTimeType.Stride { get }
    func schedule(options: SchedulerOptions?, _ action: @escaping () -> Void)
    func schedule(after date: SchedulerTimeType, tolerance: SchedulerTimeType.Stride, options: SchedulerOptions?,
                  _ action: @escaping () -> Void)
    func schedule(after date: SchedulerTimeType, interval: SchedulerTimeType.Stride, tolerance: SchedulerTimeType.Stride,
                  options: SchedulerOptions?, _ action: @escaping () -> Void) -> any Cancellable
}

extension Scheduler {
    public func schedule(_ action: @escaping () -> Void) { schedule(options: nil, action) }
    public func schedule(after date: SchedulerTimeType, _ action: @escaping () -> Void) {
        schedule(after: date, tolerance: minimumTolerance, options: nil, action)
    }
    public func schedule(after date: SchedulerTimeType, tolerance: SchedulerTimeType.Stride,
                         _ action: @escaping () -> Void) {
        schedule(after: date, tolerance: tolerance, options: nil, action)
    }
    public func schedule(after date: SchedulerTimeType, interval: SchedulerTimeType.Stride,
                         _ action: @escaping () -> Void) -> any Cancellable {
        schedule(after: date, interval: interval, tolerance: minimumTolerance, options: nil, action)
    }
    public func schedule(after date: SchedulerTimeType, interval: SchedulerTimeType.Stride,
                         tolerance: SchedulerTimeType.Stride, _ action: @escaping () -> Void) -> any Cancellable {
        schedule(after: date, interval: interval, tolerance: tolerance, options: nil, action)
    }
}

public struct ImmediateScheduler: Scheduler, Sendable {
    public typealias SchedulerOptions = Never
    public struct SchedulerTimeType: Strideable, Sendable {
        public struct Stride: Comparable, SignedNumeric, ExpressibleByFloatLiteral, Codable, Sendable,
                              SchedulerTimeIntervalConvertible {
            public var magnitude: Int
            public init(_ value: Int) { magnitude = value }
            public init(integerLiteral value: Int) { magnitude = value }
            public init(floatLiteral value: Double) { magnitude = Int(value) }
            public init?<T: BinaryInteger>(exactly source: T) {
                guard let value = Int(exactly: source) else { return nil }
                magnitude = value
            }
            public static func < (a: Self, b: Self) -> Bool { a.magnitude < b.magnitude }
            public static func + (a: Self, b: Self) -> Self { Self(a.magnitude + b.magnitude) }
            public static func - (a: Self, b: Self) -> Self { Self(a.magnitude - b.magnitude) }
            public static func * (a: Self, b: Self) -> Self { Self(a.magnitude * b.magnitude) }
            public static func += (a: inout Self, b: Self) { a = a + b }
            public static func -= (a: inout Self, b: Self) { a = a - b }
            public static func *= (a: inout Self, b: Self) { a = a * b }
            public static func seconds(_ s: Int) -> Self { 0 }
            public static func seconds(_ s: Double) -> Self { 0 }
            public static func milliseconds(_ ms: Int) -> Self { 0 }
            public static func microseconds(_ us: Int) -> Self { 0 }
            public static func nanoseconds(_ ns: Int) -> Self { 0 }
        }
        public func distance(to other: Self) -> Stride { 0 }
        public func advanced(by n: Stride) -> Self { self }
    }
    public static let shared = ImmediateScheduler()
    public var now: SchedulerTimeType { SchedulerTimeType() }
    public var minimumTolerance: SchedulerTimeType.Stride { 0 }
    public func schedule(options: Never?, _ action: @escaping () -> Void) { action() }
    public func schedule(after date: SchedulerTimeType, tolerance: SchedulerTimeType.Stride, options: Never?,
                         _ action: @escaping () -> Void) { action() }
    public func schedule(after date: SchedulerTimeType, interval: SchedulerTimeType.Stride,
                         tolerance: SchedulerTimeType.Stride, options: Never?,
                         _ action: @escaping () -> Void) -> any Cancellable {
        action()
        return Subscriptions.empty
    }
}

/// Passes each event to a closure that decides when to run it. Cancelling drops events still waiting, unless the
/// upstream has already completed.
private final class Shift<S: Subscriber>: Subscriber, Subscription, CustomStringConvertible, @unchecked Sendable {
    let description: String
    private let lock = Lock()
    private let delivery = Lock()
    private var link = Link.idle
    private var subscriber: S?
    private let run: (@escaping () -> Void) -> Void

    init(_ name: String, _ subscriber: S, run: @escaping (@escaping () -> Void) -> Void) {
        description = name
        self.subscriber = subscriber
        self.run = run
    }

    func receive(subscription: any Subscription) {
        if link.accept(subscription, lock) { subscriber?.receive(subscription: self) }
    }
    func receive(_ input: S.Input) -> Subscribers.Demand {
        guard lock({ link.isLive }) else { return .none }
        run { [self] in
            guard let subscriber = lock({ self.subscriber }) else { return }
            let more = delivery { subscriber.receive(input) }
            if more > 0 { lock { link.subscription }?.request(more) }
        }
        return .none
    }
    func receive(completion: Subscribers.Completion<S.Failure>) {
        guard lock({ link.take() }) != nil else { return }
        run { [self] in
            let subscriber = lock {
                defer { self.subscriber = nil }
                return self.subscriber
            }
            delivery { subscriber?.receive(completion: completion) }
        }
    }
    func request(_ demand: Subscribers.Demand) { lock { link.subscription }?.request(demand) }
    func cancel() {
        let subscription: (any Subscription)? = lock {
            if !link.isOver { subscriber = nil }
            return link.take()
        }
        subscription?.cancel()
    }
}

extension Publishers {
    public struct ReceiveOn<Upstream: Publisher, Context: Scheduler>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let scheduler: Context
        public let options: Context.SchedulerOptions?
        public init(upstream: Upstream, scheduler: Context, options: Context.SchedulerOptions?) {
            self.upstream = upstream
            self.scheduler = scheduler
            self.options = options
        }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let (scheduler, options) = (scheduler, options)
            upstream.subscribe(Shift("ReceiveOn", subscriber) { scheduler.schedule(options: options, $0) })
        }
    }

    public struct Delay<Upstream: Publisher, Context: Scheduler>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let interval: Context.SchedulerTimeType.Stride
        public let tolerance: Context.SchedulerTimeType.Stride
        public let scheduler: Context
        public let options: Context.SchedulerOptions?
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let plan = self
            upstream.subscribe(Shift("Delay", subscriber) {
                plan.scheduler.schedule(after: plan.scheduler.now.advanced(by: plan.interval), tolerance: plan.tolerance,
                                        options: plan.options, $0)
            })
        }
    }

    public struct SubscribeOn<Upstream: Publisher, Context: Scheduler>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let scheduler: Context
        public let options: Context.SchedulerOptions?
        public init(upstream: Upstream, scheduler: Context, options: Context.SchedulerOptions?) {
            self.upstream = upstream
            self.scheduler = scheduler
            self.options = options
        }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let (scheduler, options, upstream) = (scheduler, options, upstream)
            let away = Away(subscriber) { scheduler.schedule(options: options, $0) }
            scheduler.schedule(options: options) { upstream.subscribe(away) }
        }
    }

    /// Requests and cancels on a scheduler. Values arrive wherever the upstream sends them.
    private final class Away<S: Subscriber>: Subscriber, Subscription, CustomStringConvertible, @unchecked Sendable {
        let description = "SubscribeOn"
        private let lock = Lock()
        private var link = Link.idle
        private let subscriber: S
        private let run: (@escaping () -> Void) -> Void
        init(_ subscriber: S, run: @escaping (@escaping () -> Void) -> Void) {
            self.subscriber = subscriber
            self.run = run
        }
        func receive(subscription: any Subscription) {
            if link.accept(subscription, lock) { subscriber.receive(subscription: self) }
        }
        func receive(_ input: S.Input) -> Subscribers.Demand {
            guard lock({ link.isLive }) else { return .none }
            return subscriber.receive(input)
        }
        func receive(completion: Subscribers.Completion<S.Failure>) {
            if lock({ link.take() }) != nil { subscriber.receive(completion: completion) }
        }
        func request(_ demand: Subscribers.Demand) {
            if let subscription = lock({ link.subscription }) { run { subscription.request(demand) } }
        }
        func cancel() {
            if let subscription = lock({ link.take() }) { run(subscription.cancel) }
        }
    }

    public struct Debounce<Upstream: Publisher, Context: Scheduler>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let dueTime: Context.SchedulerTimeType.Stride
        public let scheduler: Context
        public let options: Context.SchedulerOptions?
        public init(upstream: Upstream, dueTime: Context.SchedulerTimeType.Stride, scheduler: Context,
                    options: Context.SchedulerOptions?) {
            self.upstream = upstream
            self.dueTime = dueTime
            self.scheduler = scheduler
            self.options = options
        }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            var generation = 0
            let plan = self
            upstream.subscribe(Paced("Debounce", subscriber) { paced, input in
                let mine = paced.lock {
                    generation += 1
                    return generation
                }
                let timer = Once()
                paced.replaceTimer(timer)
                timer.keep(plan.scheduler.schedule(
                    after: plan.scheduler.now.advanced(by: plan.dueTime), interval: plan.dueTime,
                    tolerance: plan.scheduler.minimumTolerance, options: plan.options
                ) {
                    timer.cancel()
                    let due = paced.lock {
                        defer { if generation == mine { generation += 1 } }
                        return generation == mine
                    }
                    if due { paced.send(input) }
                })
            } end: { paced, completion in
                paced.replaceTimer(nil)
                plan.scheduler.schedule(options: plan.options) { paced.finish(completion) }
            })
        }
    }

    public struct Throttle<Upstream: Publisher, Context: Scheduler>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let interval: Context.SchedulerTimeType.Stride
        public let scheduler: Context
        public let latest: Bool
        public init(upstream: Upstream, interval: Context.SchedulerTimeType.Stride, scheduler: Context, latest: Bool) {
            self.upstream = upstream
            self.interval = interval
            self.scheduler = scheduler
            self.latest = latest
        }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let plan = self
            var pending: Output?
            var end: Subscribers.Completion<Failure>?
            var last: Context.SchedulerTimeType?
            func emit(_ paced: Paced<S, Output>) {
                let (value, completion) = paced.lock {
                    if pending != nil, end == nil { last = plan.scheduler.now }
                    defer { pending = nil }
                    return (pending, end)
                }
                if let value { paced.send(value) }
                if let completion { paced.finish(completion) }
            }
            upstream.subscribe(Paced("Throttle", subscriber) { paced, input in
                let now = plan.scheduler.now
                let due: Context.SchedulerTimeType? = paced.lock {
                    guard paced.isWanted else { return nil }
                    guard pending == nil else {
                        if plan.latest { pending = input }
                        return nil
                    }
                    pending = input
                    return last.map { Swift.max(now, $0.advanced(by: plan.interval)) } ?? now
                }
                guard let due else { return }
                if due == now {
                    plan.scheduler.schedule { emit(paced) }
                } else {
                    plan.scheduler.schedule(after: due) { emit(paced) }
                }
            } end: { paced, completion in
                let idle = paced.lock {
                    end = completion
                    return pending == nil
                }
                if idle { plan.scheduler.schedule { emit(paced) } }
            })
        }
    }

    public struct Timeout<Upstream: Publisher, Context: Scheduler>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let interval: Context.SchedulerTimeType.Stride
        public let scheduler: Context
        public let options: Context.SchedulerOptions?
        public let customError: (() -> Failure)?
        public init(upstream: Upstream, interval: Context.SchedulerTimeType.Stride, scheduler: Context,
                    options: Context.SchedulerOptions?, customError: (() -> Failure)?) {
            self.upstream = upstream
            self.interval = interval
            self.scheduler = scheduler
            self.options = options
            self.customError = customError
        }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let plan = self
            func restart(_ paced: Paced<S, Output>) {
                let timer = Once()
                paced.replaceTimer(timer)
                timer.keep(plan.scheduler.schedule(
                    after: plan.scheduler.now.advanced(by: plan.interval), interval: plan.interval,
                    tolerance: plan.scheduler.minimumTolerance, options: plan.options
                ) {
                    timer.cancel()
                    paced.stop(plan.customError.map { .failure($0()) } ?? .finished)
                })
            }
            upstream.subscribe(Paced("Timeout", subscriber, readsAhead: false, begin: restart) { paced, input in
                restart(paced)
                plan.scheduler.schedule(options: plan.options) { paced.send(input) }
            } end: { paced, completion in
                paced.replaceTimer(nil)
                plan.scheduler.schedule(options: plan.options) { paced.finish(completion) }
            })
        }
    }

    public struct MeasureInterval<Upstream: Publisher, Context: Scheduler>: Publisher {
        public typealias Output = Context.SchedulerTimeType.Stride
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let scheduler: Context
        public init(upstream: Upstream, scheduler: Context) {
            self.upstream = upstream
            self.scheduler = scheduler
        }
        public func receive<S: Subscriber>(subscriber: S) where Output == S.Input, Failure == S.Failure {
            let scheduler = scheduler
            var last: Context.SchedulerTimeType!
            upstream.handleEvents(receiveSubscription: { _ in last = scheduler.now })
                .stage("MeasureInterval", subscriber) { _ in
                    let now = scheduler.now
                    defer { last = now }
                    return .send(last.distance(to: now))
                }
        }
    }

    public enum TimeGroupingStrategy<Context: Scheduler> {
        case byTime(Context, Context.SchedulerTimeType.Stride)
        case byTimeOrCount(Context, Context.SchedulerTimeType.Stride, Int)
    }

    public struct CollectByTime<Upstream: Publisher, Context: Scheduler>: Publisher {
        public typealias Output = [Upstream.Output]
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let strategy: TimeGroupingStrategy<Context>
        public let options: Context.SchedulerOptions?
        public init(upstream: Upstream, strategy: TimeGroupingStrategy<Context>, options: Context.SchedulerOptions?) {
            self.upstream = upstream
            self.strategy = strategy
            self.options = options
        }
        public func receive<S: Subscriber>(subscriber: S) where Failure == S.Failure, S.Input == Output {
            let (scheduler, interval, limit): (Context, Context.SchedulerTimeType.Stride, Int) = switch strategy {
            case .byTime(let scheduler, let interval): (scheduler, interval, .max)
            case .byTimeOrCount(let scheduler, let interval, let count): (scheduler, interval, count)
            }
            let options = options
            var values: Output = []
            func take(_ paced: Paced<S, Upstream.Output>) -> Output {
                paced.lock {
                    defer { values = [] }
                    return values
                }
            }
            func send(_ group: Output, _ paced: Paced<S, Upstream.Output>) {
                if !group.isEmpty { paced.send(group) }
            }
            upstream.subscribe(Paced(
                "CollectByTime", subscriber,
                begin: { paced in
                    let timer = Once()
                    paced.replaceTimer(timer)
                    timer.keep(scheduler.schedule(after: scheduler.now.advanced(by: interval), interval: interval,
                                                  tolerance: scheduler.minimumTolerance, options: options) { send(take(paced), paced) })
                },
                next: { (paced, input: Upstream.Output) in
                    let full = paced.lock {
                        values.append(input)
                        return values.count >= limit
                    }
                    guard full else { return }
                    let group = take(paced)
                    scheduler.schedule(options: options) { send(group, paced) }
                },
                end: { paced, completion in
                    paced.replaceTimer(nil)
                    scheduler.schedule(options: options) {
                        if case .finished = completion { send(take(paced), paced) }
                        paced.finish(completion)
                    }
                }))
        }
    }

    public struct CollectByCount<Upstream: Publisher>: Publisher {
        public typealias Output = [Upstream.Output]
        public typealias Failure = Upstream.Failure
        public let upstream: Upstream
        public let count: Int
        public init(upstream: Upstream, count: Int) {
            self.upstream = upstream
            self.count = count
        }
        public func receive<S: Subscriber>(subscriber: S) where Failure == S.Failure, S.Input == Output {
            upstream.subscribe(Grouper(subscriber, count))
        }
    }

    private final class Grouper<Element, S: Subscriber>: Subscriber, Subscription, CustomStringConvertible,
                                                        @unchecked Sendable where S.Input == [Element] {
        typealias Failure = S.Failure
        let description = "CollectByCount"
        private let lock = Lock()
        private var link = Link.idle
        private var values: [Element] = []
        private let subscriber: S
        private let count: Int
        init(_ subscriber: S, _ count: Int) {
            self.subscriber = subscriber
            self.count = count
        }
        func receive(subscription: any Subscription) {
            if link.accept(subscription, lock) { subscriber.receive(subscription: self) }
        }
        func receive(_ input: Element) -> Subscribers.Demand {
            let group: [Element]? = lock {
                guard link.isLive else { return nil }
                values.append(input)
                guard values.count == count else { return nil }
                defer { values = [] }
                return values
            }
            return group.map { subscriber.receive($0) * count } ?? .none
        }
        func receive(completion: Subscribers.Completion<S.Failure>) {
            guard lock({ link.take() }) != nil else { return }
            if case .finished = completion, !values.isEmpty { _ = subscriber.receive(values) }
            subscriber.receive(completion: completion)
        }
        func request(_ demand: Subscribers.Demand) { lock { link.subscription }?.request(demand * count) }
        func cancel() {
            lock {
                values = []
                return link.take()
            }?.cancel()
        }
    }
}

/// A repeating schedule that is cancelled the first time it fires, even before `keep` is called.
private final class Once: Cancellable, @unchecked Sendable {
    private let lock = Lock()
    private var token: (any Cancellable)?
    private var over = false
    func keep(_ token: any Cancellable) {
        let late = lock {
            if !over { self.token = token }
            return over
        }
        if late { token.cancel() }
    }
    func cancel() {
        lock {
            over = true
            defer { token = nil }
            return token
        }?.cancel()
    }
}

/// Sends on its own schedule. When it reads ahead, it drops values nobody has asked for by then.
private final class Paced<S: Subscriber, Input>: Subscriber, Subscription, CustomStringConvertible, @unchecked Sendable {
    typealias Failure = S.Failure
    let description: String
    let lock = Lock()
    private let delivery = Lock()
    private var link = Link.idle
    private var subscriber: S?
    private var demand = Subscribers.Demand.none
    private var timer: Once?
    private let readsAhead: Bool
    private let begin: (Paced) -> Void
    private let next: (Paced, Input) -> Void
    private let end: (Paced, Subscribers.Completion<Failure>) -> Void

    init(_ name: String, _ subscriber: S, readsAhead: Bool = true, begin: @escaping (Paced) -> Void = { _ in },
         next: @escaping (Paced, Input) -> Void,
         end: @escaping (Paced, Subscribers.Completion<Failure>) -> Void) {
        description = name
        self.subscriber = subscriber
        self.readsAhead = readsAhead
        self.begin = begin
        self.next = next
        self.end = end
    }

    var isWanted: Bool { demand > 0 }

    func receive(subscription: any Subscription) {
        guard link.accept(subscription, lock) else { return }
        begin(self)
        subscriber?.receive(subscription: self)
        if readsAhead { subscription.request(.unlimited) }
    }
    func receive(_ input: Input) -> Subscribers.Demand {
        if lock({ link.isLive }) { next(self, input) }
        return .none
    }
    func receive(completion: Subscribers.Completion<Failure>) {
        if lock({ link.take() }) != nil { end(self, completion) }
    }
    func request(_ demand: Subscribers.Demand) {
        guard demand > 0 else { return }
        add(demand)
    }
    private func add(_ demand: Subscribers.Demand) {
        lock {
            self.demand += demand
            return readsAhead ? nil : link.subscription
        }?.request(demand)
    }
    func cancel() { close().1?.cancel() }

    func send(_ value: S.Input) {
        let subscriber: S? = lock {
            guard demand > 0 else { return nil }
            demand -= 1
            return self.subscriber
        }
        guard let subscriber else { return }
        let more = delivery { subscriber.receive(value) }
        if more > 0 { add(more) }
    }
    func finish(_ completion: Subscribers.Completion<Failure>) {
        let subscriber = close().0
        delivery { subscriber?.receive(completion: completion) }
    }
    /// Cancels the upstream, then finishes.
    func stop(_ completion: Subscribers.Completion<Failure>) {
        lock { link.take() }?.cancel()
        finish(completion)
    }
    func replaceTimer(_ timer: Once?) {
        lock {
            defer { self.timer = timer }
            return self.timer
        }?.cancel()
    }
    private func close() -> (S?, (any Subscription)?) {
        replaceTimer(nil)
        return lock {
            defer { subscriber = nil }
            return (subscriber, link.take())
        }
    }
}

extension Publisher {
    public func receive<S: Scheduler>(on scheduler: S, options: S.SchedulerOptions? = nil) -> Publishers.ReceiveOn<Self, S> {
        .init(upstream: self, scheduler: scheduler, options: options)
    }
    public func subscribe<S: Scheduler>(on scheduler: S,
                                        options: S.SchedulerOptions? = nil) -> Publishers.SubscribeOn<Self, S> {
        .init(upstream: self, scheduler: scheduler, options: options)
    }
    public func delay<S: Scheduler>(
        for interval: S.SchedulerTimeType.Stride, tolerance: S.SchedulerTimeType.Stride? = nil, scheduler: S,
        options: S.SchedulerOptions? = nil
    ) -> Publishers.Delay<Self, S> {
        .init(upstream: self, interval: interval, tolerance: tolerance ?? scheduler.minimumTolerance,
              scheduler: scheduler, options: options)
    }
    public func debounce<S: Scheduler>(for dueTime: S.SchedulerTimeType.Stride, scheduler: S,
                                       options: S.SchedulerOptions? = nil) -> Publishers.Debounce<Self, S> {
        .init(upstream: self, dueTime: dueTime, scheduler: scheduler, options: options)
    }
    public func throttle<S: Scheduler>(for interval: S.SchedulerTimeType.Stride, scheduler: S,
                                       latest: Bool) -> Publishers.Throttle<Self, S> {
        .init(upstream: self, interval: interval, scheduler: scheduler, latest: latest)
    }
    public func timeout<S: Scheduler>(
        _ interval: S.SchedulerTimeType.Stride, scheduler: S, options: S.SchedulerOptions? = nil,
        customError: (() -> Failure)? = nil
    ) -> Publishers.Timeout<Self, S> {
        .init(upstream: self, interval: interval, scheduler: scheduler, options: options, customError: customError)
    }
    public func measureInterval<S: Scheduler>(using scheduler: S,
                                              options: S.SchedulerOptions? = nil) -> Publishers.MeasureInterval<Self, S> {
        .init(upstream: self, scheduler: scheduler)
    }
    public func collect(_ count: Int) -> Publishers.CollectByCount<Self> { .init(upstream: self, count: count) }
    public func collect<S: Scheduler>(_ strategy: Publishers.TimeGroupingStrategy<S>,
                                      options: S.SchedulerOptions? = nil) -> Publishers.CollectByTime<Self, S> {
        .init(upstream: self, strategy: strategy, options: options)
    }
}
