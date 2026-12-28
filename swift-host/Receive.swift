@_exported import protocol Combine.ObservableObject
@_exported import struct Combine.Published
#if VPHONE_COMBINE
import Combine
import Glibc

extension View {
    /// Runs the action for each value while the view is on screen.
    public func onReceive<P: Publisher>(_ publisher: P, perform action: @escaping (P.Output) -> Void) -> some View
        where P.Failure == Never {
        let content = group
        return Group { tree in
            var receiver: Receiver<P>!
            let nodes = tree.keep(beside: content) { (previous: Receiver<P>?) in
                if let previous, previous.watches(publisher) {
                    previous.listener.action = action
                    previous.isRebuilt = true
                    receiver = previous
                } else {
                    receiver = Receiver(publisher, Listener(tree.receivers, action))
                }
                return receiver
            }
            tree.report(receiver)
            return nodes
        }
    }
}

/// The onReceive actions of one screen. Values that a publisher sends as it is subscribed run at once. Later ones
/// wait until the button action or timer that sent them is over, as on Apple.
final class Receivers: @unchecked Sendable {
    private let lock = UnsafeMutablePointer<pthread_mutex_t>.allocate(capacity: 1)
    private var sent: [() -> Void] = []
    fileprivate private(set) var subscribing = false
    typealias Built = (place: [Identity], receiver: any Subscribing)
    private var shown: String?, screen: String?
    private var started: [Built] = []
    /// Whether an action ran since the last screen.
    var hasReceived = false

    init() { pthread_mutex_init(lock, nil) }
    deinit {
        pthread_mutex_destroy(lock)
        lock.deallocate()
    }
    private func locked<T>(_ body: () -> T) -> T {
        pthread_mutex_lock(lock)
        defer { pthread_mutex_unlock(lock) }
        return body()
    }

    fileprivate func send(_ action: @escaping () -> Void) { locked { sent.append(action) } }

    /// Runs the actions that are waiting, and any they cause. Returns whether there were any.
    @MainActor @discardableResult func deliver() -> Bool {
        var count = 0
        while count < 10_000, let action = locked({ sent.isEmpty ? nil : sent.removeFirst() }) {
            count += 1
            action()
        }
        if count > 0 { hasReceived = true }
        if count == 10_000 { Host.unsupported = "onReceive actions keep sending more values, so they never end." }
        return count > 0
    }

    /// The views to subscribe. A publisher that has finished, such as Just, is subscribed again when its view is built
    /// again for another screen, except inside an `if` or a `ForEach`.
    @MainActor func waiting(_ built: [Built], showing nodes: [Node]) -> [Built] {
        guard built.contains(where: { $0.receiver.isNew || $0.receiver.isFinished }) else { return [] }
        screen = nil
        if built.contains(where: \.receiver.isFinished) { screen = Node.text(of: nodes) }
        started = built.filter { place, receiver in
            defer { receiver.isRebuilt = false }
            return receiver.isNew || receiver.isFinished && receiver.isRebuilt && screen != shown && Reporter.choices(place) == 0
        }
        return started
    }

    /// Subscribes a view. Values that arrive at once run its action now.
    @MainActor func start(_ receiver: any Subscribing) {
        subscribing = true
        if receiver.subscribe() { hasReceived = true }
        subscribing = false
    }

    @MainActor func finish(showing nodes: [Node]) {
        if started.contains(where: \.receiver.isFinished) { shown = screen ?? Node.text(of: nodes) }
        started = []
    }
}

protocol Subscribing: AnyObject {
    var isNew: Bool { get }
    /// Whether its view was built since the last screen.
    var isRebuilt: Bool { get set }
    var isFinished: Bool { get }
    /// Subscribes unless a subscription is still running. Returns whether a value arrived.
    func subscribe() -> Bool
}

/// One onReceive of one view. Going away ends its subscription.
private final class Receiver<P: Publisher>: Subscribing where P.Failure == Never {
    private let publisher: P
    let listener: Listener<P.Output>
    var isRebuilt = true

    init(_ publisher: P, _ listener: Listener<P.Output>) {
        self.publisher = publisher
        self.listener = listener
    }

    deinit { listener.cancel() }

    /// SwiftUI also keeps a subscription while the view passes the same publisher. This compares stored
    /// bytes, because publishers need not be Equatable.
    func watches(_ other: P) -> Bool {
        withUnsafeBytes(of: publisher) { a in
            withUnsafeBytes(of: other) { b in a.count == 0 || memcmp(a.baseAddress!, b.baseAddress!, a.count) == 0 }
        }
    }

    var isNew: Bool { listener.state == .new }
    var isFinished: Bool { listener.state == .finished }

    func subscribe() -> Bool {
        guard listener.state != .running else { return false }
        listener.state = .running
        listener.received = false
        publisher.subscribe(listener)
        return listener.received
    }
}

private final class Listener<Input>: Subscriber {
    enum State { case new, running, finished, cancelled }
    var action: (Input) -> Void
    var state = State.new
    var received = false
    private let receivers: Receivers
    private var subscription: (any Subscription)?

    init(_ receivers: Receivers, _ action: @escaping (Input) -> Void) {
        self.receivers = receivers
        self.action = action
    }

    func cancel() {
        state = .cancelled
        subscription?.cancel()
        subscription = nil
    }
    func receive(subscription: any Subscription) {
        guard state == .running, self.subscription == nil else { return subscription.cancel() }
        self.subscription = subscription
        subscription.request(.unlimited)
    }
    func receive(_ input: Input) -> Subscribers.Demand {
        if receivers.subscribing {
            received = true
            action(input)
        } else {
            receivers.send { [weak self] in
                guard let self, state != .cancelled else { return }
                action(input)
            }
        }
        return .none
    }
    func receive(completion: Subscribers.Completion<Never>) {
        subscription = nil
        if state == .running { state = .finished }
    }
}
#endif
