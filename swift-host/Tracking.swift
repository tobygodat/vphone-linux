import Combine
import Glibc
#if VPHONE_OBSERVATION
@_spi(SwiftUI) import Observation
#endif

/// Apple lets any thread use a view's state. Here it belongs to the main thread, and an app that uses it from another
/// one stops, because that could show an old value or crash now and then.
enum MainThread {
    /// A number in glibc, but a pointer in the library that Arm guests use.
    private struct Thread: @unchecked Sendable { let id = pthread_self() }
    private static let main = Thread()

    /// Call this on the main thread first.
    static func note() { _ = main }

    static var isCurrent: Bool { pthread_equal(main.id, pthread_self()) != 0 }

    static func require(for what: StaticString) {
        if !isCurrent {
            fatalError("\(what) from a background thread. This host needs the main thread for it. Use DispatchQueue.main.async or @MainActor.")
        }
    }
}

/// What a view on screen is doing while the tree is built. Reads made now belong to it.
@MainActor enum Reading {
    /// A view's body, or the host placing what that body returned.
    enum Part { case body, result }
    static var record: Record?
    static var part = Part.body

    /// For a field or toggle, which reads its value again after a check changed it. The value may be a property that tells
    /// nobody of its changes, such as one of a model without `@Published`. The view's body doesn't run for it, as on iOS.
    static func again<T>(after write: @escaping (T) -> Void) -> (T) -> Void {
        guard let reader = record?.reader(for: part) else { return write }
        return {
            write($0)
            Changes.shared.add(reader)
        }
    }

    /// Runs app code and notes the @Observable properties it reads. A body needs this once, around all of it.
    static func track<T>(_ code: () -> T) -> T {
        #if VPHONE_OBSERVATION
        guard let record else { return code() }
        let reader = record.reader(for: part)
        // A view that never runs again needs no way to end this early.
        if record.isRepeated { return Probe().track(code, for: reader) }
        // The property holds its new value by then, also when another thread sets it.
        return withObservationTracking(code, didSet: { tracking in
            tracking.cancel()
            #if VPHONE_EVENTUALLY
            Motion.willChange()
            #endif
            Changes.shared.add(reader)
        })
        #else
        return code()
        #endif
    }
}

#if VPHONE_OBSERVATION
/// Ends one tracking when the view runs again. Otherwise each run would leave something behind in the model until the
/// property changes. The library hands out the way to end it only after a change, so this reads and changes its own.
final class Probe: Observable, @unchecked Sendable {
    private let registrar = ObservationRegistrar()
    private let main = pthread_self()
    private var isAsking = false
    private var tracking: ObservationTracking?
    private var key: Int { 0 }

    func track<T>(_ code: () -> T, for reader: Reader) -> T {
        let result = withObservationTracking({
            registrar.access(self, keyPath: \.key)
            return code()
        }, didSet: { [weak self] tracking in
            if let self, pthread_equal(main, pthread_self()) != 0, isAsking {
                self.tracking = tracking
            } else {
                tracking.cancel()
                #if VPHONE_EVENTUALLY
                Motion.willChange()
                #endif
                Changes.shared.add(reader)
            }
        })
        isAsking = true
        registrar.withMutation(of: self, keyPath: \.key) {}
        isAsking = false
        reader.probes.append(self)
        return result
    }

    func stop() { tracking?.cancel() }
}
#endif

/// One run of one part of a view. It stops counting when that part runs again or the view goes away.
final class Reader: @unchecked Sendable {
    // Only the main thread uses the record. It clears this before it goes away.
    private(set) unowned(unsafe) var record: Record?
    #if VPHONE_OBSERVATION
    fileprivate var probes: [Probe] = []
    #endif
    let part: Reading.Part
    /// Whether something it read has changed. Only the main thread uses this.
    var isOutdated = false

    init(_ record: Record, _ part: Reading.Part) {
        self.record = record
        self.part = part
    }

    /// The main thread calls this when a later run has replaced this one.
    func stop() {
        record = nil
        #if VPHONE_OBSERVATION
        for probe in probes { probe.stop() }
        probes = []
        #endif
    }
}

/// Reads that are out of date. Any thread may add to it, and the next build empties it.
final class Changes: @unchecked Sendable {
    static let shared = Changes()
    private let lock = UnsafeMutablePointer<pthread_mutex_t>.allocate(capacity: 1)
    private var readers: [Reader] = []
    private var late: [Reader] = []
    private var isOwn = false
    private let main = pthread_self()

    private init() { pthread_mutex_init(lock, nil) }

    /// Pass `again` when the new value may not be stored yet, so that the build after the next one looks once more.
    func add(_ reader: Reader, again: Bool = false) {
        pthread_mutex_lock(lock)
        defer { pthread_mutex_unlock(lock) }
        readers.append(reader)
        if again { late.append(reader) }
        if pthread_equal(main, pthread_self()) != 0 { isOwn = true }
    }

    /// `isOwn` tells whether the main thread made any of these changes, rather than other threads all of them.
    func take() -> (readers: [Reader], isOwn: Bool) {
        pthread_mutex_lock(lock)
        defer { pthread_mutex_unlock(lock) }
        guard !readers.isEmpty else { return ([], false) }
        defer { (readers, late, isOwn) = (late, [], false) }
        return (readers, isOwn)
    }
}

/// A value of the host that views can read. Call `read` when it is read and `changed` after it changes.
@MainActor class Source {
    private var readers: [Reader] = []
    private var limit = 8

    final func read() {
        MainThread.require(for: "View state was read")
        guard let reader = Reading.record?.reader(for: Reading.part), readers.last !== reader else { return }
        if readers.count >= limit {
            readers.removeAll { $0.record == nil }
            limit = max(8, readers.count * 2)
        }
        readers.append(reader)
    }

    final func changed() {
        MainThread.require(for: "View state was changed")
        let current = Reading.record?.reader(for: Reading.part)
        let readers = readers
        self.readers = []
        for reader in readers where reader.record != nil {
            if reader === current { self.readers.append(reader) } else { Changes.shared.add(reader) }
        }
    }
}

/// Runs a view's body again whenever an observed object says that it will change.
final class Watch {
    let object: AnyObject
    private let cancel: () -> Void

    @MainActor init<Object: ObservableObject>(_ object: Object, for reader: Reader) {
        self.object = object
        let listener = Listener<Object.ObjectWillChangePublisher.Output>(reader)
        cancel = listener.cancel
        object.objectWillChange.subscribe(listener)
    }

    deinit { cancel() }

    private final class Listener<Input>: Subscriber {
        private let reader: Reader
        private let main = pthread_self()
        private var subscription: (any Subscription)?

        init(_ reader: Reader) { self.reader = reader }

        func cancel() {
            subscription?.cancel()
            subscription = nil
        }
        func receive(subscription: any Subscription) {
            self.subscription = subscription
            subscription.request(.unlimited)
        }
        func receive(_ input: Input) -> Subscribers.Demand {
            #if VPHONE_EVENTUALLY
            Motion.willChange()
            #endif
            Changes.shared.add(reader, again: pthread_equal(main, pthread_self()) == 0)
            return .none
        }
        func receive(completion: Subscribers.Completion<Never>) { subscription = nil }
    }
}
