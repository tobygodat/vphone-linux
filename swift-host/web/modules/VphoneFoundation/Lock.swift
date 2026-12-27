import Glibc
import Synchronization

public struct os_unfair_lock_s: Sendable {
    public var _os_unfair_lock_opaque: UInt32
    public init() { _os_unfair_lock_opaque = 0 }
    public init(_os_unfair_lock_opaque: UInt32) { self._os_unfair_lock_opaque = _os_unfair_lock_opaque }
}
public typealias os_unfair_lock = os_unfair_lock_s
public typealias os_unfair_lock_t = UnsafeMutablePointer<os_unfair_lock_s>

private func thread() -> UInt32 { UInt32(truncatingIfNeeded: UInt(pthread_self()) >> 12) }

private func owner(_ lock: os_unfair_lock_t) -> UnsafeMutablePointer<Atomic<UInt32>> {
    UnsafeMutableRawPointer(lock).assumingMemoryBound(to: Atomic<UInt32>.self)
}

public func os_unfair_lock_trylock(_ lock: os_unfair_lock_t) -> Bool {
    owner(lock).pointee.compareExchange(expected: 0, desired: thread(), ordering: .acquiringAndReleasing).exchanged
}
public func os_unfair_lock_lock(_ lock: os_unfair_lock_t) {
    while !os_unfair_lock_trylock(lock) {
        precondition(owner(lock).pointee.load(ordering: .relaxed) != thread(), "os_unfair_lock is already held by this thread")
        sched_yield()
    }
}
public func os_unfair_lock_unlock(_ lock: os_unfair_lock_t) {
    os_unfair_lock_assert_owner(lock)
    owner(lock).pointee.store(0, ordering: .releasing)
}
public func os_unfair_lock_assert_owner(_ lock: os_unfair_lock_t) {
    precondition(owner(lock).pointee.load(ordering: .relaxed) == thread(), "os_unfair_lock is not held by this thread")
}
public func os_unfair_lock_assert_not_owner(_ lock: os_unfair_lock_t) {
    precondition(owner(lock).pointee.load(ordering: .relaxed) != thread(), "os_unfair_lock is held by this thread")
}
