import VphoneFoundation

public struct OSAllocatedUnfairLock<State>: @unchecked Sendable {
    final class Box {
        var state: State
        let raw = os_unfair_lock_t.allocate(capacity: 1)
        init(_ state: State) {
            self.state = state
            raw.initialize(to: os_unfair_lock())
        }
        deinit { raw.deallocate() }
    }
    let box: Box

    public init(initialState: State) { box = Box(initialState) }
    public init(uncheckedState initialState: State) { box = Box(initialState) }

    public func withLock<R>(_ body: @Sendable (inout State) throws -> R) rethrows -> R where R: Sendable {
        try withLockUnchecked(body)
    }
    public func withLockUnchecked<R>(_ body: (inout State) throws -> R) rethrows -> R {
        lock()
        defer { unlock() }
        return try body(&box.state)
    }
    public func withLockIfAvailable<R>(_ body: @Sendable (inout State) throws -> R) rethrows -> R? where R: Sendable {
        guard lockIfAvailable() else { return nil }
        defer { unlock() }
        return try body(&box.state)
    }

    public func lock() { os_unfair_lock_lock(box.raw) }
    public func unlock() { os_unfair_lock_unlock(box.raw) }
    public func lockIfAvailable() -> Bool { os_unfair_lock_trylock(box.raw) }

    public enum Ownership: Hashable, Sendable { case owner, notOwner }
    public func precondition(_ condition: Ownership) {
        condition == .owner ? os_unfair_lock_assert_owner(box.raw) : os_unfair_lock_assert_not_owner(box.raw)
    }
}

extension OSAllocatedUnfairLock where State == Void {
    public init() { box = Box(()) }
    public func withLock<R>(_ body: @Sendable () throws -> R) rethrows -> R where R: Sendable { try withLockUnchecked { _ in try body() } }
    public func withLockUnchecked<R>(_ body: () throws -> R) rethrows -> R { try withLockUnchecked { _ in try body() } }
}
