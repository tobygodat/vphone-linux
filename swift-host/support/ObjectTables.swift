import Foundation

/// How a table holds its objects. Every object is one of Swift, so what is for plain memory has no effect.
open class NSPointerFunctions: NSObject {
    public struct Options: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let strongMemory = Options([]), objectPersonality = Options([])
        public static let opaqueMemory = Options(rawValue: 2), mallocMemory = Options(rawValue: 3), machVirtualMemory = Options(rawValue: 4)
        public static let weakMemory = Options(rawValue: 5)
        public static let opaquePersonality = Options(rawValue: 1 << 8), objectPointerPersonality = Options(rawValue: 2 << 8)
        public static let cStringPersonality = Options(rawValue: 3 << 8), structPersonality = Options(rawValue: 4 << 8)
        public static let integerPersonality = Options(rawValue: 5 << 8), copyIn = Options(rawValue: 1 << 16)

        fileprivate var isWeak: Bool { rawValue & 0xff == 5 }
        fileprivate var byIdentity: Bool { rawValue >> 8 & 0xff != 0 }
    }
}

/// An object that a table keeps or only watches. Its hash stays the same when the object is gone.
private struct Held: Hashable {
    private let strong: AnyObject?
    private weak var watched: AnyObject?
    private let hash: Int
    private let byIdentity: Bool

    init(_ given: Any, _ options: NSPointerFunctions.Options) {
        var object = given as AnyObject
        if options.contains(.copyIn), let copying = object as? any NSCopying { object = copying.copy(with: nil) as AnyObject }
        (strong, watched, byIdentity) = (options.isWeak ? nil : object, object, options.byIdentity)
        hash = byIdentity ? ObjectIdentifier(object).hashValue : (object as? NSObject)?.hash ?? ObjectIdentifier(object).hashValue
    }

    var object: AnyObject? { strong ?? watched }

    func hash(into hasher: inout Hasher) { hasher.combine(hash) }
    static func == (one: Held, other: Held) -> Bool {
        guard one.hash == other.hash, let mine = one.object, let theirs = other.object else { return false }
        return mine === theirs || !one.byIdentity && (mine as? NSObject)?.isEqual(theirs) == true
    }
}

/// A set that can hold its objects weakly.
open class NSHashTable<ObjectType>: NSObject {
    private let options: NSPointerFunctions.Options
    private var held: Set<Held> = []
    private var limit = 16

    public init(options: NSPointerFunctions.Options = [], capacity: Int = 0) { self.options = options }
    public override convenience init() { self.init(options: []) }
    open class func weakObjects() -> NSHashTable<ObjectType> { NSHashTable(options: .weakMemory) }

    /// Forget the objects that are gone, each time the table has doubled.
    private func tidy() {
        guard options.isWeak, held.count >= limit else { return }
        held = held.filter { $0.object != nil }
        limit = max(16, held.count * 2)
    }

    open var allObjects: [ObjectType] { held.compactMap { $0.object as? ObjectType } }
    open var anyObject: ObjectType? { held.lazy.compactMap { $0.object as? ObjectType }.first }
    open var count: Int { held.reduce(0) { $0 + ($1.object == nil ? 0 : 1) } }
    open var setRepresentation: Set<AnyHashable> { Set(held.compactMap { $0.object as? AnyHashable }) }
    open func member(_ object: ObjectType?) -> ObjectType? {
        object.flatMap { wanted in held.firstIndex(of: Held(wanted, options)).flatMap { held[$0].object as? ObjectType } }
    }
    open func contains(_ object: ObjectType?) -> Bool { member(object) != nil }
    open func add(_ object: ObjectType?) {
        guard let object else { return }
        tidy()
        held.insert(Held(object, options))
    }
    open func remove(_ object: ObjectType?) { if let object { held.remove(Held(object, options)) } }
    open func removeAllObjects() { held = [] }
    open func objectEnumerator() -> NSEnumerator { NSArray(array: allObjects).objectEnumerator() }

    open func intersects(_ other: NSHashTable<ObjectType>) -> Bool { allObjects.contains { other.contains($0) } }
    open func isSubset(of other: NSHashTable<ObjectType>) -> Bool { allObjects.allSatisfy { other.contains($0) } }
    open func intersect(_ other: NSHashTable<ObjectType>) { for object in allObjects where !other.contains(object) { remove(object) } }
    open func union(_ other: NSHashTable<ObjectType>) { for object in other.allObjects { add(object) } }
    open func minus(_ other: NSHashTable<ObjectType>) { for object in other.allObjects { remove(object) } }
}

/// A dictionary that can hold its keys and its values weakly. An entry is gone when either is.
open class NSMapTable<KeyType, ObjectType>: NSObject {
    private let keyOptions, valueOptions: NSPointerFunctions.Options
    private var held: [Held: Held] = [:]
    private var limit = 16

    public init(keyOptions: NSPointerFunctions.Options = [], valueOptions: NSPointerFunctions.Options = [], capacity: Int = 0) {
        (self.keyOptions, self.valueOptions) = (keyOptions, valueOptions)
    }
    public override convenience init() { self.init(keyOptions: []) }
    open class func strongToStrongObjects() -> NSMapTable<KeyType, ObjectType> { NSMapTable() }
    open class func weakToStrongObjects() -> NSMapTable<KeyType, ObjectType> { NSMapTable(keyOptions: .weakMemory) }
    open class func strongToWeakObjects() -> NSMapTable<KeyType, ObjectType> { NSMapTable(valueOptions: .weakMemory) }
    open class func weakToWeakObjects() -> NSMapTable<KeyType, ObjectType> { NSMapTable(keyOptions: .weakMemory, valueOptions: .weakMemory) }

    private var alive: [(KeyType, ObjectType)] {
        held.compactMap { key, value in
            guard let key = key.object as? KeyType, let value = value.object as? ObjectType else { return nil }
            return (key, value)
        }
    }

    open var count: Int { held.reduce(0) { $0 + ($1.key.object == nil || $1.value.object == nil ? 0 : 1) } }
    open func object(forKey key: KeyType?) -> ObjectType? { key.flatMap { held[Held($0, keyOptions)]?.object as? ObjectType } }
    /// `nil` as the object takes the entry out.
    open func setObject(_ object: ObjectType?, forKey key: KeyType?) {
        guard let key else { return }
        if keyOptions.isWeak || valueOptions.isWeak, held.count >= limit {
            held = held.filter { $0.key.object != nil && $0.value.object != nil }
            limit = max(16, held.count * 2)
        }
        held[Held(key, keyOptions)] = object.map { Held($0, valueOptions) }
    }
    open func removeObject(forKey key: KeyType?) { if let key { held[Held(key, keyOptions)] = nil } }
    open func removeAllObjects() { held = [:] }
    open func keyEnumerator() -> NSEnumerator { NSArray(array: alive.map(\.0)).objectEnumerator() }
    open func objectEnumerator() -> NSEnumerator? { NSArray(array: alive.map(\.1)).objectEnumerator() }
    open func dictionaryRepresentation() -> [AnyHashable: ObjectType] {
        alive.reduce(into: [:]) { if let key = $1.0 as? AnyHashable { $0[key] = $1.1 } }
    }
}
