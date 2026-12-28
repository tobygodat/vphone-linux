import Foundation

// Swift on Linux has no Objective-C runtime. The package keeps its constraints and labels beside a view with these two.
enum _Policy { case OBJC_ASSOCIATION_RETAIN_NONATOMIC, OBJC_ASSOCIATION_COPY_NONATOMIC }

private final class Kept {
    weak var owner: AnyObject?
    var values: [UnsafeRawPointer: Any] = [:]
    init(_ owner: AnyObject) { self.owner = owner }
}
private let lock = NSLock()
nonisolated(unsafe) private var kept: [ObjectIdentifier: Kept] = [:]

func objc_getAssociatedObject(_ object: Any, _ key: UnsafeRawPointer) -> Any? {
    let object = object as AnyObject
    return lock.withLock {
        guard let found = kept[ObjectIdentifier(object)], found.owner === object else { return nil }
        return found.values[key]
    }
}

func objc_setAssociatedObject(_ object: Any, _ key: UnsafeRawPointer, _ value: Any?, _ policy: _Policy) {
    let object = object as AnyObject
    lock.withLock {
        let id = ObjectIdentifier(object)
        if kept[id]?.owner !== object {
            kept = kept.filter { $0.value.owner != nil }
            kept[id] = Kept(object)
        }
        kept[id]!.values[key] = value
    }
}
