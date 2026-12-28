import Glibc

public struct OSAllocatedUnfairLock<State>: @unchecked Sendable {
    fileprivate final class Box {
        var state: State
        let mutex = UnsafeMutablePointer<pthread_mutex_t>.allocate(capacity: 1)
        init(_ state: State) {
            self.state = state
            pthread_mutex_init(mutex, nil)
        }
        deinit {
            pthread_mutex_destroy(mutex)
            mutex.deallocate()
        }
    }
    fileprivate let box: Box

    public init(uncheckedState initialState: State) { box = Box(initialState) }
    public func withLockUnchecked<Result>(_ body: (inout State) throws -> Result) rethrows -> Result {
        pthread_mutex_lock(box.mutex)
        defer { pthread_mutex_unlock(box.mutex) }
        return try body(&box.state)
    }
    public func withLockIfAvailableUnchecked<Result>(_ body: (inout State) throws -> Result) rethrows -> Result? {
        guard pthread_mutex_trylock(box.mutex) == 0 else { return nil }
        defer { pthread_mutex_unlock(box.mutex) }
        return try body(&box.state)
    }
    public func withLock<Result: Sendable>(_ body: @Sendable (inout State) throws -> Result) rethrows -> Result { try withLockUnchecked(body) }
    public func withLockIfAvailable<Result: Sendable>(_ body: @Sendable (inout State) throws -> Result) rethrows -> Result? {
        try withLockIfAvailableUnchecked(body)
    }
}

extension OSAllocatedUnfairLock where State: Sendable {
    public init(initialState: State) { self.init(uncheckedState: initialState) }
}

extension OSAllocatedUnfairLock where State == Void {
    public init() { self.init(uncheckedState: ()) }
    public func lock() { pthread_mutex_lock(box.mutex) }
    public func unlock() { pthread_mutex_unlock(box.mutex) }
    public func lockIfAvailable() -> Bool { pthread_mutex_trylock(box.mutex) == 0 }
    public func withLockUnchecked<Result>(_ body: () throws -> Result) rethrows -> Result { try withLockUnchecked { _ in try body() } }
    public func withLock<Result: Sendable>(_ body: @Sendable () throws -> Result) rethrows -> Result { try withLockUnchecked { _ in try body() } }
}

/// The memory that iOS would still give an app: a fixed 1 GB.
public func os_proc_available_memory() -> Int { 1 << 30 }
