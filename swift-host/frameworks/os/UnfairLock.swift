import Glibc

/// Larger than Apple's 4 bytes. As on iOS, a thread that takes it twice, or gives back a lock it doesn't hold, stops the app.
public struct os_unfair_lock_s: @unchecked Sendable {
    fileprivate var mutex = pthread_mutex_t()
    public init() { mutex.__data.__kind = Int32(PTHREAD_MUTEX_ERRORCHECK.rawValue) }
}
public typealias os_unfair_lock = os_unfair_lock_s
public typealias os_unfair_lock_t = UnsafeMutablePointer<os_unfair_lock_s>

public func os_unfair_lock_lock(_ lock: os_unfair_lock_t) {
    if pthread_mutex_lock(&lock.pointee.mutex) != 0 { fatalError("os_unfair_lock is already held by this thread") }
}
public func os_unfair_lock_trylock(_ lock: os_unfair_lock_t) -> Bool { pthread_mutex_trylock(&lock.pointee.mutex) == 0 }
public func os_unfair_lock_unlock(_ lock: os_unfair_lock_t) {
    if pthread_mutex_unlock(&lock.pointee.mutex) != 0 { fatalError("os_unfair_lock is not held by this thread") }
}
