// Contexts: the scratchpads objects live in. A context fetches from its store coordinator (or
// from its parent context), tracks what changed, and on `save()` writes the changes to the
// stores (or pushes them into its parent). Every context sees the stores' current rows when it
// fetches: an object it holds with no unsaved changes takes the stored values (what Core Data's
// `automaticallyMergesChangesFromParent` and `mergeChanges(fromContextDidSave:)` give).
//
// Not Core Data: blocks passed to `perform` run at once, on the caller's thread (Core Data
// queues them on the context's queue).

import Combine
@_spi(Storage) import SwiftUI

/// Constants that indicate the concurrency pattern of a context.
public enum NSManagedObjectContextConcurrencyType: UInt, Sendable {
    case confinementConcurrencyType = 0
    case privateQueueConcurrencyType = 1
    case mainQueueConcurrencyType = 2
}

/// A policy object that resolves conflicts between the persistent store and in-memory objects.
open class NSMergePolicy: @unchecked Sendable {
    public enum MergePolicyType: UInt, Sendable {
        case errorMergePolicyType = 0, mergeByPropertyStoreTrumpMergePolicyType, mergeByPropertyObjectTrumpMergePolicyType
        case overwriteMergePolicyType, rollbackMergePolicyType
    }
    public let mergeType: MergePolicyType
    public init(merge ty: MergePolicyType) { mergeType = ty }

    public static let error = NSMergePolicy(merge: .errorMergePolicyType)
    public static let mergeByPropertyStoreTrump = NSMergePolicy(merge: .mergeByPropertyStoreTrumpMergePolicyType)
    public static let mergeByPropertyObjectTrump = NSMergePolicy(merge: .mergeByPropertyObjectTrumpMergePolicyType)
    public static let overwrite = NSMergePolicy(merge: .overwriteMergePolicyType)
    public static let rollback = NSMergePolicy(merge: .rollbackMergePolicyType)
}

/// An object whose stored values changed after its context read them.
open class NSMergeConflict: @unchecked Sendable {
    public let sourceObject: NSManagedObject
    init(sourceObject: NSManagedObject) { self.sourceObject = sourceObject }
}

/// Objects with the same values for attributes that have to be unique.
open class NSConstraintConflict: @unchecked Sendable {
    public let constraint: [String]
    public let databaseObject: NSManagedObject?
    public let conflictingObjects: [NSManagedObject]
    init(constraint: [String], databaseObject: NSManagedObject?, conflictingObjects: [NSManagedObject]) {
        (self.constraint, self.databaseObject, self.conflictingObjects) = (constraint, databaseObject, conflictingObjects)
    }
}

nonisolated(unsafe) public let NSErrorMergePolicy: Any = NSMergePolicy.error
nonisolated(unsafe) public let NSMergeByPropertyStoreTrumpMergePolicy: Any = NSMergePolicy.mergeByPropertyStoreTrump
nonisolated(unsafe) public let NSMergeByPropertyObjectTrumpMergePolicy: Any = NSMergePolicy.mergeByPropertyObjectTrump
nonisolated(unsafe) public let NSOverwriteMergePolicy: Any = NSMergePolicy.overwrite
nonisolated(unsafe) public let NSRollbackMergePolicy: Any = NSMergePolicy.rollback

// The keys of a save notification's user info.
public let NSInsertedObjectsKey = "inserted"
public let NSUpdatedObjectsKey = "updated"
public let NSDeletedObjectsKey = "deleted"
public let NSRefreshedObjectsKey = "refreshed"
public let NSInvalidatedObjectsKey = "invalidated"
public let NSInvalidatedAllObjectsKey = "invalidatedAll"

extension Notification.Name {
    public static let NSManagedObjectContextWillSave = Notification.Name("NSManagedObjectContextWillSaveNotification")
    public static let NSManagedObjectContextDidSave = Notification.Name("NSManagedObjectContextDidSaveNotification")
    public static let NSManagedObjectContextObjectsDidChange = Notification.Name("NSManagedObjectContextObjectsDidChangeNotification")
    public static let NSPersistentStoreRemoteChange = Notification.Name("NSPersistentStoreRemoteChangeNotification")
}

/// A relationship's value in a row: the keys (`Entity/p3`) of the objects it holds.
enum _CDRef {
    case one(String)
    case many([String], ordered: Bool)
}

/// An object's values as a row: attributes as values, relationships as `_CDRef`s.
typealias _CDRow = [String: Any]

/// An object that represents a single object space or scratch pad that you use to fetch,
/// create, and save managed objects.
open class NSManagedObjectContext: CustomStringConvertible, @unchecked Sendable {
    public let concurrencyType: NSManagedObjectContextConcurrencyType
    public var name: String?
    public var transactionAuthor: String?
    nonisolated(unsafe) static weak var _vphoneMain: NSManagedObjectContext?
    /// No undo history is kept.
    public var undoManager: UndoManager? { get { nil } set { if newValue != nil { fatalError("vphone: Core Data undo is not available") } } }
    /// Whether objects with unsaved changes take what other contexts save. The others take it at the next fetch either way.
    public var automaticallyMergesChangesFromParent = false
    public var mergePolicy: Any = NSMergePolicy.error
    public var stalenessInterval: TimeInterval = -1
    public var shouldDeleteInaccessibleFaults = true
    public var retainsRegisteredObjects = false
    public var propagatesDeletesAtEndOfEvent = true
    public var userInfo: [AnyHashable: Any] = [:]

    private var _coordinator: NSPersistentStoreCoordinator?
    /// The coordinator the context fetches from and saves to (its parent's, for a child).
    public var persistentStoreCoordinator: NSPersistentStoreCoordinator? {
        get { _coordinator ?? parent?.persistentStoreCoordinator }
        set {
            _coordinator = newValue
            newValue?._attach(self)
            if concurrencyType == .mainQueueConcurrencyType { Self._vphoneMain = self }
        }
    }
    /// The parent context: a save pushes the changes there instead of to the stores.
    public var parent: NSManagedObjectContext? {
        didSet { _syncedVersion = -1 }
    }

    var _model: NSManagedObjectModel? { persistentStoreCoordinator?.managedObjectModel }

    /// The objects the context holds, by ID key (`Entity/p3`, `Entity/t17`).
    var _registered: [String: NSManagedObject] = [:]
    private var _inserted: [NSManagedObject] = []
    private var _deleted: [NSManagedObject] = []
    /// An object was inserted and deleted again since the last save, which counts as a change.
    private var _forgotInserted = false
    /// Counts the context's changes (a child context syncs when its parent's count moved).
    private(set) var _version = 0
    /// The source version (the coordinator's generation, or the parent's version) last synced.
    private var _syncedVersion = -1
    private var _observers: [Int: (Bool) -> Void] = [:]
    private var _objectObservers: [Int: (NSManagedObject) -> Void] = [:]
    private var _pendingObservers: [Int: () -> Void] = [:]
    private var _nextObserver = 0

    public init(concurrencyType ct: NSManagedObjectContextConcurrencyType) {
        concurrencyType = ct
    }

    @available(*, deprecated, message: "Use init(concurrencyType:)")
    public convenience init() { self.init(concurrencyType: .confinementConcurrencyType) }

    // MARK: State

    public var hasChanges: Bool { _forgotInserted || !_inserted.isEmpty || !_deleted.isEmpty || _registered.values.contains { $0.isUpdated } }
    public var insertedObjects: Set<NSManagedObject> { Set(_inserted) }
    public var updatedObjects: Set<NSManagedObject> { Set(_registered.values.filter { $0.isUpdated }) }
    public var deletedObjects: Set<NSManagedObject> { Set(_deleted) }
    public var registeredObjects: Set<NSManagedObject> { Set(_registered.values) }

    // MARK: Observing (the SwiftUI fetch requests)

    /// Tells `run` after every change and every save the context sees; `run` gets whether the
    /// change happened on the main actor (in a main-queue context).
    @_spi(Storage) public func _observe(_ run: @escaping (Bool) -> Void) -> () -> Void {
        _nextObserver += 1
        let id = _nextObserver
        _observers[id] = run
        return { [weak self] in self?._observers[id] = nil }
    }

    private func _tellObservers(onMain: Bool) {
        for observer in Array(_observers.values) { observer(onMain) }
    }

    /// Tells `run` which object changed, after every change to one (the fetched results
    /// controllers, which tell their delegates of updates).
    func _observeObjects(_ run: @escaping (NSManagedObject) -> Void) -> () -> Void {
        _nextObserver += 1
        let id = _nextObserver
        _objectObservers[id] = run
        return { [weak self] in self?._objectObservers[id] = nil }
    }

    /// Runs `run` when the context processes its pending changes (`processPendingChanges()`,
    /// and after a save): the fetched results controllers catch up then.
    func _observePendingChanges(_ run: @escaping () -> Void) -> () -> Void {
        _nextObserver += 1
        let id = _nextObserver
        _pendingObservers[id] = run
        return { [weak self] in self?._pendingObservers[id] = nil }
    }

    /// An object changed (a property set, an object inserted or deleted).
    func _objectDidChange(_ object: NSManagedObject, isNew: Bool = false) {
        _version += 1
        _note(object, isNew: isNew)
        for observer in Array(_objectObservers.values) { observer(object) }
        let outer = _changing
        _changing = object
        defer { _changing = outer }
        _tellObservers(onMain: concurrencyType == .mainQueueConcurrencyType)
    }

    var _changing: NSManagedObject?

    // MARK: Telling of changes

    /// What changed since the last notification, in order, and which of these objects are new.
    private var _event: [NSManagedObject] = []
    private var _eventSeen: Set<ObjectIdentifier> = []
    private var _eventNew: Set<ObjectIdentifier> = []
    private var _eventRefreshed: [NSManagedObject] = []
    private var _actionsEnd: AnyObject?

    /// The changes of one event are told together: when the action ends, or before a save or a rollback.
    private func _note(_ object: NSManagedObject, isNew: Bool = false, isRefreshed: Bool = false) {
        if _actionsEnd == nil, concurrencyType == .mainQueueConcurrencyType, Thread.isMainThread {
            let context = self
            MainActor.assumeIsolated {
                context._actionsEnd = whenActionsEnd { [weak context] in context?._endEvent() }
            }
        }
        if isNew { _eventNew.insert(ObjectIdentifier(object)) }
        if isRefreshed {
            if !_eventRefreshed.contains(where: { $0 === object }) { _eventRefreshed.append(object) }
        } else if _eventSeen.insert(ObjectIdentifier(object)).inserted {
            _event.append(object)
        }
    }

    private func _endEvent() {
        if !_event.isEmpty || !_eventRefreshed.isEmpty { processPendingChanges() }
    }

    private func _announce() {
        guard !_event.isEmpty || !_eventRefreshed.isEmpty else { return }
        let present = _event.filter { $0.managedObjectContext === self }
        let new = _eventNew, refreshed = _eventRefreshed
        (_event, _eventSeen, _eventNew, _eventRefreshed) = ([], [], [], [])
        let deleted = present.filter(\.isDeleted), kept = present.filter { !$0.isDeleted }
        _tell(inserted: kept.filter { new.contains(ObjectIdentifier($0)) }, updated: kept.filter { !new.contains(ObjectIdentifier($0)) },
              deleted: deleted, refreshed: refreshed)
    }

    private func _tell(
        inserted: [NSManagedObject] = [], updated: [NSManagedObject] = [], deleted: [NSManagedObject] = [], refreshed: [NSManagedObject] = []
    ) {
        var info: [AnyHashable: Any] = [:]
        for (key, objects) in [(NSInsertedObjectsKey, inserted), (NSUpdatedObjectsKey, updated), (NSDeletedObjectsKey, deleted),
                               (NSRefreshedObjectsKey, refreshed)] where !objects.isEmpty {
            info[key] = Set(objects)
        }
        guard !info.isEmpty else { return }
        NotificationCenter.default.post(name: .NSManagedObjectContextObjectsDidChange, object: self, userInfo: info)
    }

    /// The stores changed (another context saved, or a batch request ran): the next fetch
    /// takes the new rows, and fetch requests refetch.
    func _sourceDidChange(onMain: Bool) {
        _tellObservers(onMain: onMain)
    }

    // MARK: Registering

    func _register(_ object: NSManagedObject) {
        object.managedObjectContext = self
        _registered[object.objectID._key] = object
    }

    func _unregister(_ object: NSManagedObject) {
        if _registered[object.objectID._key] === object { _registered[object.objectID._key] = nil }
    }

    /// The object's ID changed (saved: temporary to permanent).
    func _rekey(_ object: NSManagedObject, from oldKey: String) {
        if _registered[oldKey] === object { _registered[oldKey] = nil }
        _registered[object.objectID._key] = object
    }

    /// Registers an object with the context (an object made with `insertInto: nil`, or one
    /// deleted and inserted again).
    open func insert(_ object: NSManagedObject) {
        if object.managedObjectContext === self {
            if object.isDeleted {
                object.isDeleted = false
                _deleted.removeAll { $0 === object }
                _objectDidChange(object)
            }
            return
        }
        _register(object)
        object.isInserted = true
        _inserted.append(object)
        object.awakeFromInsert()
        // Values set before the insert count as changes.
        for key in object._values.keys { object._changedKeys.insert(key) }
        _objectDidChange(object, isNew: true)
    }

    /// Marks the object to be deleted from its store at the next save; its relationships'
    /// delete rules run now (nullify, cascade, deny).
    open func delete(_ object: NSManagedObject) {
        guard object.managedObjectContext === self, !object.isDeleted else { return }
        object.prepareForDeletion()
        if object.isInserted {
            object.isInserted = false
            _inserted.removeAll { $0 === object }
            _forgotInserted = true
            object.isDeleted = true
        } else {
            object.isDeleted = true
            _deleted.append(object)
        }
        for case let relationship as NSRelationshipDescription in object.entity.properties {
            let targets = object._targets(relationship.name)
            guard !targets.isEmpty else { continue }
            switch relationship.deleteRule {
            case .denyDeleteRule:
                object._deniedBy = relationship.name
            case .cascadeDeleteRule:
                for target in targets { delete(target) }
            case .nullifyDeleteRule, .noActionDeleteRule:
                break
            }
            if relationship.deleteRule != .noActionDeleteRule, let inverse = relationship.inverseRelationship {
                for target in targets where !target.isDeleted { target._inverseRemove(inverse, object) }
            }
        }
        if !_inserted.contains(where: { $0 === object }) && !_deleted.contains(where: { $0 === object }) {
            // An inserted object deleted before a save: it was never stored.
            _unregister(object)
            _objectDidChange(object)
            object.managedObjectContext = nil
            return
        }
        _objectDidChange(object)
    }

    // MARK: Fetching

    /// The rows the context's source holds now: the stores' (a root context) or the parent's
    /// objects as they are in the parent (a child context).
    private func _sourceVersion() -> Int {
        if let parent {
            parent._sync()
            return parent._version
        }
        return persistentStoreCoordinator?._generation ?? 0
    }

    private func _sourceRows() -> [String: _CDRow] {
        if let parent {
            var rows: [String: _CDRow] = [:]
            for object in parent._registered.values where !object.isDeleted {
                rows[object.objectID._key] = _cdRow(of: object)
            }
            return rows
        }
        return persistentStoreCoordinator?._rows() ?? [:]
    }

    /// Objects saved since they were registered here (by this context, a child's parent or
    /// another context): they take their permanent IDs.
    func _adoptPermanentIDs() {
        guard let coordinator = persistentStoreCoordinator, !coordinator._permanentKeys.isEmpty else { return }
        for (key, object) in _registered where object.objectID.isTemporaryID {
            guard let permanent = coordinator._permanentKeys[key], let id = coordinator._objectID(forKey: permanent) else { continue }
            object.objectID = id
            _rekey(object, from: key)
            if let index = _inserted.firstIndex(where: { $0 === object }), parent == nil {
                // Saved by another context: no longer an insertion here.
                _inserted.remove(at: index)
                object.isInserted = false
            }
        }
    }

    /// Takes the source's rows: objects not held yet are made, held objects with no unsaved
    /// changes take the rows' values, and held objects whose rows are gone are let go.
    func _sync(force: Bool = false, merging: Bool = false) {
        _adoptPermanentIDs()
        let version = _sourceVersion()
        guard force || version != _syncedVersion else { return }
        _syncedVersion = version
        let rows = _sourceRows()

        _cdApplyingSnapshot = true
        defer { _cdApplyingSnapshot = false }

        // Gone from the source: let go, unless this context changed or inserted them.
        for (key, object) in _registered where rows[key] == nil && !object.hasChanges {
            object.managedObjectContext = nil
            _registered[key] = nil
        }
        var made: [NSManagedObject] = []
        var refreshed: [(NSManagedObject, _CDRow)] = []
        for key in rows.keys._inStoreOrder(_CDOrder.init(_:)) {
            guard let row = rows[key] else { continue }
            if let object = _registered[key] {
                guard !object.hasChanges else {
                    if merging || automaticallyMergesChangesFromParent { object._rebase(on: row) }
                    continue
                }
                if row.contains(where: { !($1 is _CDRef) && !_cdEqual($1, object._held[$0]) }) { object._willTakeValues() }
                refreshed.append((object, row))
                continue
            }
            guard let id = _objectID(forKey: key) else { continue }
            let object = id.entity.managedObjectClass.init(entity: id.entity, insertInto: nil)
            object.objectID = id
            object._held = [:]
            _register(object)
            made.append(object)
            refreshed.append((object, row))
        }
        // Attributes first, then relationships (every object of the rows is registered now).
        for (object, row) in refreshed {
            for (key, value) in row where !(value is _CDRef) { object._held[key] = value }
            for property in object.entity.properties where row[property.name] == nil && !property.isTransient {
                object._held[property.name] = nil
            }
        }
        for (object, row) in refreshed {
            for case let relationship as NSRelationshipDescription in object.entity.properties {
                switch row[relationship.name] as? _CDRef {
                case .one(let key)?:
                    object._held[relationship.name] = _registered[key]
                case .many(let keys, let ordered)?:
                    let objects = keys.compactMap { _registered[$0] }
                    if ordered {
                        var set = NSOrderedSet()
                        for object in objects { set._append(object) }
                        object._held[relationship.name] = set
                    } else {
                        object._held[relationship.name] = Set<AnyHashable>(objects.map { AnyHashable($0) })
                    }
                case nil:
                    object._held[relationship.name] = relationship.isToMany ? (relationship.isOrdered ? NSOrderedSet() as Any : Set<AnyHashable>() as Any) : nil
                }
            }
            object._committed = object._held
            object._changedKeys = []
        }
        _cdApplyingSnapshot = false
        for object in made { object.awakeFromFetch() }
        if !refreshed.isEmpty { _version += 1 }
    }

    /// The ID a key names, in this context's source.
    private func _objectID(forKey key: String) -> NSManagedObjectID? {
        if let parent, let object = parent._registered[key] { return object.objectID }
        return persistentStoreCoordinator?._objectID(forKey: key)
    }

    /// The objects that satisfy the request, in its order.
    func _entity<T>(of request: NSFetchRequest<T>) -> NSEntityDescription? {
        if let entity = request.entity { return entity }
        guard let name = request.entityName else { return nil }
        return _model?.entitiesByName[name] ?? _CDModelRegistry.entity(named: name)
    }

    func _objects<T>(for request: NSFetchRequest<T>) throws -> [NSManagedObject] {
        // Recorded: a fetch tells of deletions first, but not of insertions or updates.
        if _event.contains(where: \.isDeleted) { processPendingChanges() }
        _sync()
        guard let entity = _entity(of: request) else {
            throw NSError(domain: NSCocoaErrorDomain, code: 134060, userInfo: [NSLocalizedDescriptionKey: "A fetch request must have an entity (\(request.entityName ?? "none named"))."])
        }
        var objects = _registered.values.filter { object in
            !object.isDeleted && (object.entity === entity || (request.includesSubentities && object.entity.isKindOf(entity: entity))
                || (object.entity.name == entity.name))
        }
        if !request.includesPendingChanges { objects.removeAll { $0.isInserted } }
        objects = objects._inStoreOrder { _CDOrder($0.objectID) }
        if let predicate = request.predicate { objects = objects.filter { predicate.evaluate(with: $0) } }
        var sorted = NSSortDescriptor._sort(objects, by: request.sortDescriptors ?? []).compactMap { $0 as? NSManagedObject }
        if request.fetchOffset > 0 { sorted = Array(sorted.dropFirst(request.fetchOffset)) }
        if request.fetchLimit > 0 { sorted = Array(sorted.prefix(request.fetchLimit)) }
        return sorted
    }

    /// Returns an array of items of the type the request names that meet its criteria.
    open func fetch<T>(_ request: NSFetchRequest<T>) throws -> [T] {
        if request.resultType == .dictionaryResultType {
            let groups = (request.propertiesToGroupBy ?? []).compactMap(_cdPropertyName)
            if !groups.isEmpty || (request.propertiesToFetch ?? []).contains(where: { ($0 as? NSExpressionDescription)?._sumsUp == true }) {
                return try _summary(request, groups).compactMap { $0 as? T }
            }
        }
        let objects = try _objects(for: request)
        switch request.resultType {
        case .managedObjectResultType:
            return objects.compactMap { $0 as? T }
        case .managedObjectIDResultType:
            return objects.compactMap { $0.objectID as? T }
        case .countResultType:
            return [NSNumber(value: objects.count)].compactMap { $0 as? T }
        case .dictionaryResultType:
            let all: [Any] = _entity(of: request).map { $0.attributesByName.keys.sorted() } ?? []
            let names = (request.propertiesToFetch ?? all).compactMap(_cdPropertyName)
            let made = (request.propertiesToFetch ?? []).compactMap { $0 as? NSExpressionDescription }
            var rows: [[String: Any]] = objects.map { object in
                var row: [String: Any] = [:]
                for name in names {
                    if let value = _cdValue(of: object, keyPath: name) {
                        if let related = value as? NSManagedObject { row[name] = related.objectID } else { row[name] = value }
                    }
                }
                for column in made { row[column.name] = _cdUnwrap(column.expression?._value(object, variables: [:])) }
                return row
            }
            if request.returnsDistinctResults {
                var seen: [String] = []
                rows = rows.filter { row in
                    let signature = names.map { "\(row[$0] ?? "nil")" }.joined(separator: "\u{1F}")
                    if seen.contains(signature) { return false }
                    seen.append(signature)
                    return true
                }
            }
            return rows.compactMap { $0 as? T }
        }
    }

    /// The number of objects the request would return.
    open func count<T>(for request: NSFetchRequest<T>) throws -> Int {
        try _objects(for: request).count
    }

    /// The object with the ID (made from its row if the context does not hold it yet).
    open func object(with objectID: NSManagedObjectID) -> NSManagedObject {
        if let object = _registered[objectID._key] { return object }
        _sync()
        if let object = _registered[objectID._key] { return object }
        // A deleted or unknown ID: an object of the entity with no values (Core Data's fault,
        // which raises when it is read).
        let object = objectID.entity.managedObjectClass.init(entity: objectID.entity, insertInto: nil)
        object.objectID = objectID
        object.managedObjectContext = self
        return object
    }

    /// The object with the ID, or an error when no store holds it.
    open func existingObject(with objectID: NSManagedObjectID) throws -> NSManagedObject {
        if let object = _registered[objectID._key] { return object }
        _sync()
        if let object = _registered[objectID._key] { return object }
        throw NSError(domain: NSCocoaErrorDomain, code: 133000, userInfo: [NSLocalizedDescriptionKey: "No object with the ID \(objectID)."])
    }

    /// The object with the ID if the context holds it.
    open func registeredObject(for objectID: NSManagedObjectID) -> NSManagedObject? { _registered[objectID._key] }

    /// The rows of a dictionary fetch whose columns sum up objects, one for each group.
    private func _summary<T>(_ request: NSFetchRequest<T>, _ groups: [String]) throws -> [[String: Any]] {
        let (limit, offset) = (request.fetchLimit, request.fetchOffset)
        (request.fetchLimit, request.fetchOffset) = (0, 0)
        defer { (request.fetchLimit, request.fetchOffset) = (limit, offset) }
        var order: [[String]] = groups.isEmpty ? [[]] : [], members: [[String]: [NSManagedObject]] = [:]
        for object in try _objects(for: request) {
            let group = groups.map { "\(_cdUnwrap(_cdValue(of: object, keyPath: $0)) ?? "nil")" }
            if members[group] == nil, !groups.isEmpty { order.append(group) }
            members[group, default: []].append(object)
        }
        var rows = order.map { group in
            var row: [String: Any] = [:]
            for property in request.propertiesToFetch ?? [] {
                if let column = property as? NSExpressionDescription {
                    row[column.name] = column._value(of: members[group] ?? [])
                } else if let name = _cdPropertyName(property), let value = _cdUnwrap(_cdValue(of: members[group]?.first, keyPath: name)) {
                    row[name] = (value as? NSManagedObject)?.objectID ?? value
                }
            }
            return row
        }
        if let having = request.havingPredicate { rows = rows.filter { having.evaluate(with: $0) } }
        rows = Array(rows.dropFirst(offset))
        return limit > 0 ? Array(rows.prefix(limit)) : rows
    }

    private func _insertBatch(_ request: NSBatchInsertRequest) throws -> NSBatchInsertResult {
        guard let entity = request.entity ?? _model?.entitiesByName[request.entityName] else {
            throw NSError(domain: NSCocoaErrorDomain, code: 134060, userInfo: [NSLocalizedDescriptionKey: "A batch insert must have an entity."])
        }
        let scratch = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
        scratch.persistentStoreCoordinator = persistentStoreCoordinator
        scratch.mergePolicy = mergePolicy
        var made: [NSManagedObject] = []
        func add(_ fill: (NSManagedObject) -> Bool) -> Bool {
            let object = entity.managedObjectClass.init(entity: entity, insertInto: scratch)
            if fill(object) { scratch.delete(object); return false }
            made.append(object)
            return true
        }
        for values in request.objectsToInsert ?? [] { _ = add { $0.setValuesForKeys(values); return false } }
        if let handler = request.dictionaryHandler {
            while add({ object in
                let values = NSMutableDictionary()
                if handler(values) { return true }
                for case let (key as String, value) in values { object.setValue(value is NSNull ? nil : value, forKey: key) }
                return false
            }) {}
        }
        if let handler = request.managedObjectHandler { while add(handler) {} }
        try scratch.save()
        switch request.resultType {
        case .statusOnly: return NSBatchInsertResult(result: true)
        case .objectIDs: return NSBatchInsertResult(result: made.filter { !$0.isDeleted }.map(\.objectID))
        case .count: return NSBatchInsertResult(result: made.count)
        }
    }

    /// Runs a store request: a batch delete removes the matching rows from the stores.
    open func execute(_ request: NSPersistentStoreRequest) throws -> NSPersistentStoreResult {
        if let fetch = request as? NSFetchRequest<NSFetchRequestResult> {
            return NSAsynchronousFetchResult(finalResult: try self.fetch(fetch).map { $0 as Any })
        }
        if let history = request as? NSPersistentHistoryChangeRequest { return _executeHistory(history) }
        if let insert = request as? NSBatchInsertRequest { return try _insertBatch(insert) }
        guard let delete = request as? NSBatchDeleteRequest else {
            throw NSError(domain: NSCocoaErrorDomain, code: 134091, userInfo: [NSLocalizedDescriptionKey: "Unsupported store request \(type(of: request))."])
        }
        guard let coordinator = persistentStoreCoordinator else {
            throw NSError(domain: NSCocoaErrorDomain, code: 134060, userInfo: [NSLocalizedDescriptionKey: "The context has no coordinator."])
        }
        var ids = delete.objectIDs ?? []
        if let fetch = delete.fetchRequest {
            // The stores' rows, not this context's unsaved changes (a batch request runs in
            // the store).
            let scratch = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
            scratch.persistentStoreCoordinator = coordinator
            let saved = fetch.includesPendingChanges
            fetch.includesPendingChanges = false
            defer { fetch.includesPendingChanges = saved }
            ids = try scratch._objects(for: fetch).map(\.objectID)
        }
        try coordinator._deleteRows(ids.map(\._key), by: self)
        switch delete.resultType {
        case .resultTypeStatusOnly: return NSBatchDeleteResult(result: true)
        case .resultTypeObjectIDs: return NSBatchDeleteResult(result: ids)
        case .resultTypeCount: return NSBatchDeleteResult(result: ids.count)
        }
    }

    /// Merges the objects a save notification names (here: the context takes the stores' rows).
    open func mergeChanges(fromContextDidSave notification: Notification) {
        _sync(force: true, merging: true)
        _tellObservers(onMain: concurrencyType == .mainQueueConcurrencyType)
    }

    /// Merges a remote save's changes into the contexts (they take the stores' rows).
    open class func mergeChanges(fromRemoteContextSave changeNotificationData: [AnyHashable: Any], into contexts: [NSManagedObjectContext]) {
        for context in contexts { context.mergeChanges(fromContextDidSave: Notification(name: .NSManagedObjectContextDidSave)) }
    }

    // MARK: Saving

    /// Writes the context's changes to its stores (or into its parent).
    open func save() throws {
        guard hasChanges else { return }
        // A child's objects saved through its parent since: their permanent IDs, so the
        // parent finds them.
        _adoptPermanentIDs()
        _announce()
        NotificationCenter.default.post(name: .NSManagedObjectContextWillSave, object: self, userInfo: nil)
        if parent == nil, automaticallyMergesChangesFromParent { _sync() }
        func updatedNow() -> [NSManagedObject] {
            _registered.values.filter { $0.isUpdated }._inStoreOrder { _CDOrder($0.objectID) }
        }
        var inserted = _inserted, deleted = _deleted, updated = updatedNow()
        for object in inserted + updated { object.willSave() }
        _announce()
        for object in inserted { try object.validateForInsert() }
        for object in updated { try object.validateForUpdate() }
        for object in deleted { try object.validateForDelete() }
        if parent == nil {
            try _resolveConflicts()
            (inserted, deleted, updated) = (_inserted, _deleted, updatedNow())
        }

        if let parent {
            _push(into: parent, inserted: inserted, updated: updated, deleted: deleted)
        } else {
            guard let coordinator = persistentStoreCoordinator, !coordinator.persistentStores.isEmpty else {
                throw NSError(domain: NSCocoaErrorDomain, code: 134060, userInfo: [NSLocalizedDescriptionKey: "This context has no persistent stores to save to."])
            }
            try coordinator._save(inserted: inserted, updated: updated, deleted: deleted, by: self)
        }

        for object in deleted {
            _unregister(object)
            object.managedObjectContext = nil
        }
        _inserted = []
        _deleted = []
        _forgotInserted = false
        for object in inserted + updated {
            object.isInserted = false
            object._changedKeys = []
            object._committed = object._values
            object.didSave()
        }
        for object in deleted { object.didSave() }
        _version += 1
        if parent == nil { _syncedVersion = persistentStoreCoordinator?._generation ?? _syncedVersion }
        NotificationCenter.default.post(name: .NSManagedObjectContextDidSave, object: self, userInfo: [
            NSInsertedObjectsKey: Set(inserted), NSUpdatedObjectsKey: Set(updated), NSDeletedObjectsKey: Set(deleted),
        ])
        _tellObservers(onMain: concurrencyType == .mainQueueConcurrencyType)
        processPendingChanges()
    }

    /// Before a save: settles what other contexts saved since this one read it, and values that have to be unique, as the
    /// merge policy says.
    private func _resolveConflicts() throws {
        let policy = (mergePolicy as? NSMergePolicy)?.mergeType ?? .errorMergePolicyType
        func fail(_ code: Int, _ conflicts: [Any], _ text: String) -> NSError {
            NSError(domain: NSCocoaErrorDomain, code: code, userInfo: ["conflictList": conflicts, NSLocalizedDescriptionKey: text])
        }
        let rows = _sourceRows()
        let stale = _registered.values.compactMap { object -> (NSManagedObject, _CDRow, [String])? in
            guard object.isUpdated || object.isDeleted, let row = rows[object.objectID._key] else { return nil }
            let moved = object._movedKeys(row)
            return moved.isEmpty ? nil : (object, row, moved)
        }
        if policy == .errorMergePolicyType, !stale.isEmpty {
            throw fail(NSManagedObjectMergeError, stale.map { NSMergeConflict(sourceObject: $0.0) }, "Could not merge changes.")
        }
        for (object, row, moved) in stale where !object.isDeleted {
            switch policy {
            case .mergeByPropertyObjectTrumpMergePolicyType:
                object._rebase(on: row)
            case .mergeByPropertyStoreTrumpMergePolicyType:
                object._changedKeys.subtract(moved)
                object._rebase(on: row)
            case .rollbackMergePolicyType:
                object._willTakeValues()
                object._changedKeys = []
                object._held = object._committed
                object._rebase(on: row)
            case .errorMergePolicyType, .overwriteMergePolicyType:
                break
            }
        }

        let entities = (_model?.entities ?? []).filter { !$0._uniqueNames.isEmpty }
        guard !entities.isEmpty else { return }
        _sync()
        var conflicts: [NSConstraintConflict] = []
        for entity in entities {
            for names in entity._uniqueNames {
                var seen: [[String]: NSManagedObject] = [:]
                let objects = _registered.values.filter { $0.entity === entity && !$0.isDeleted }
                for object in objects._inStoreOrder({ _CDOrder($0.objectID) }) {
                    let values = names.compactMap { name in object._values[name].map { "\($0)" } }
                    guard values.count == names.count else { continue }
                    guard let first = seen[values] else { seen[values] = object; continue }
                    guard first.hasChanges || object.hasChanges else { continue }
                    let (kept, dropped) = object.hasChanges ? (first, object) : (object, first)
                    seen[values] = kept
                    if policy == .errorMergePolicyType {
                        conflicts.append(NSConstraintConflict(constraint: names, databaseObject: kept.isInserted ? nil : kept, conflictingObjects: [dropped]))
                        continue
                    }
                    if policy == .mergeByPropertyObjectTrumpMergePolicyType || policy == .overwriteMergePolicyType {
                        for key in dropped._changedKeys.sorted() {
                            if entity.relationshipsByName[key] != nil, dropped._targets(key).isEmpty { continue }
                            kept.setValue(dropped.value(forKey: key), forKey: key)
                        }
                    }
                    delete(dropped)
                }
            }
        }
        if !conflicts.isEmpty { throw fail(NSManagedObjectConstraintMergeError, conflicts, "Could not merge changes.") }
    }

    /// A child's save: the parent holds the inserted objects (with the same IDs), takes the
    /// changed values, and deletes the deleted objects.
    private func _push(into parent: NSManagedObjectContext, inserted: [NSManagedObject], updated: [NSManagedObject], deleted: [NSManagedObject]) {
        parent._sync()
        var counterpart: [ObjectIdentifier: NSManagedObject] = [:]
        for object in inserted {
            let copy = object.entity.managedObjectClass.init(entity: object.entity, insertInto: nil)
            copy.objectID = object.objectID
            copy._values = [:]
            parent._register(copy)
            copy.isInserted = true
            parent._inserted.append(copy)
            parent._note(copy, isNew: true)
            counterpart[ObjectIdentifier(object)] = copy
        }
        func inParent(_ object: NSManagedObject) -> NSManagedObject? {
            counterpart[ObjectIdentifier(object)] ?? parent._registered[object.objectID._key]
        }
        for object in inserted + updated {
            guard let target = inParent(object) else { continue }
            let keys = object.isInserted ? Set(object._values.keys).union(object._changedKeys) : object._changedKeys
            for key in keys {
                if let relationship = object.entity.relationshipsByName[key] {
                    let objects = object._targets(key).compactMap(inParent)
                    target._setRelationship(relationship, relationship.isToMany ? objects as Any : objects.first as Any)
                } else {
                    target.setValue(object._values[key], forKey: key)
                }
            }
        }
        for object in deleted {
            if let target = parent._registered[object.objectID._key] { parent.delete(target) }
        }
        parent._version += 1
        parent._tellObservers(onMain: concurrencyType == .mainQueueConcurrencyType)
    }

    /// Discards the context's unsaved changes.
    open func rollback() {
        _announce()
        var restored: [NSManagedObject] = []
        for object in _inserted {
            object.isInserted = false
            _unregister(object)
            object.managedObjectContext = nil
        }
        _inserted = []
        for object in _deleted { object.isDeleted = false; object._deniedBy = nil }
        _deleted = []
        _forgotInserted = false
        for object in _registered.values where !object._changedKeys.isEmpty || object.isDeleted {
            object._willTakeValues()
            object._values = object._committed
            object._changedKeys = []
            object.isDeleted = false
            restored.append(object)
        }
        _version += 1
        // Recorded: iOS tells of the restored objects twice.
        for _ in 0..<2 { _tell(updated: restored) }
        _tellObservers(onMain: concurrencyType == .mainQueueConcurrencyType)
    }

    /// Lets go of every object the context holds.
    open func reset() {
        for object in _registered.values { object.managedObjectContext = nil }
        _registered = [:]
        _inserted = []
        _deleted = []
        _forgotInserted = false
        _syncedVersion = -1
        _version += 1
        _tellObservers(onMain: concurrencyType == .mainQueueConcurrencyType)
    }

    /// The object takes its stored values again (`mergeChanges` keeps its unsaved changes).
    open func refresh(_ object: NSManagedObject, mergeChanges flag: Bool) {
        guard object.managedObjectContext === self, !object.isInserted else { return }
        if flag {
            if object.hasChanges { _sourceRows()[object.objectID._key].map(object._rebase) } else { _sync(force: true) }
            return
        }
        object._willTakeValues()
        object._values = object._committed
        object._changedKeys = []
        _sync(force: true)
        object.isFault = true
        _note(object, isRefreshed: true)
    }

    /// Every object without unsaved changes takes its stored values again.
    open func refreshAllObjects() { _sync(force: true) }

    /// Brings what follows the context's changes up to date now (its fetched results
    /// controllers), rather than at the end of the event.
    open func processPendingChanges() {
        for observer in Array(_pendingObservers.values) { observer() }
        _announce()
    }

    /// Gives the objects their permanent IDs now (here: the IDs they get when saved, assigned
    /// at the save).
    open func obtainPermanentIDs(for objects: [NSManagedObject]) throws {}

    open func shouldHandleInaccessibleFault(_ fault: NSManagedObject, for oid: NSManagedObjectID, triggeredByProperty property: NSPropertyDescription?) -> Bool { true }

    // MARK: Running work

    /// The context whose block runs on this thread.
    static var _running: NSManagedObjectContext? {
        get { Thread.current.threadDictionary["vphone.CoreData.running"] as? NSManagedObjectContext }
        set { Thread.current.threadDictionary["vphone.CoreData.running"] = newValue }
    }

    private func _run<T>(_ block: () throws -> T) rethrows -> T {
        let outer = Self._running
        Self._running = self
        defer { Self._running = outer }
        return try block()
    }

    /// Runs the block (at once here; Core Data runs it on the context's queue).
    open func perform(_ block: @escaping () -> Void) { _run(block) }

    /// Runs the block and returns when it has run.
    open func performAndWait(_ block: () -> Void) { _run(block) }

    /// Runs the block and returns its value.
    public func performAndWait<T>(_ block: () throws -> T) rethrows -> T { try _run(block) }

    /// How an asynchronous `perform` schedules its block.
    public enum ScheduledTaskType: Sendable {
        case immediate, enqueued
    }

    /// Runs the block on the context and returns its value.
    nonisolated(nonsending) public func perform<T>(schedule: ScheduledTaskType = .immediate, _ block: @escaping () throws -> T) async rethrows -> T {
        try _run(block)
    }

    open var description: String { "<NSManagedObjectContext: \(name ?? "unnamed"), \(_registered.count) objects>" }

    // MARK: Notification names, as Core Data spells them on the class

    public static let willSaveObjectsNotification = Notification.Name.NSManagedObjectContextWillSave
    public static let didSaveObjectsNotification = Notification.Name.NSManagedObjectContextDidSave
    public static let didChangeObjectsNotification = Notification.Name.NSManagedObjectContextObjectsDidChange
    public static let didMergeChangesObjectIDsNotification = Notification.Name("NSManagedObjectContextDidMergeChangesObjectIDsNotification")
    public static let didSaveObjectIDsNotification = Notification.Name("NSManagedObjectContextDidSaveObjectIDsNotification")

    /// The keys of a change notification's user info.
    public struct NotificationKey: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let insertedObjects = NotificationKey(rawValue: NSInsertedObjectsKey)
        public static let updatedObjects = NotificationKey(rawValue: NSUpdatedObjectsKey)
        public static let deletedObjects = NotificationKey(rawValue: NSDeletedObjectsKey)
        public static let refreshedObjects = NotificationKey(rawValue: NSRefreshedObjectsKey)
        public static let invalidatedObjects = NotificationKey(rawValue: NSInvalidatedObjectsKey)
        public static let invalidatedAllObjects = NotificationKey(rawValue: NSInvalidatedAllObjectsKey)
    }
}

/// The order objects come out of a store: by entity, saved objects by number, then the
/// inserted ones in the order they were made.
struct _CDOrder: Comparable {
    let entity: Substring, isTemporary: Bool, number: Int

    init(_ id: NSManagedObjectID) { (entity, isTemporary, number) = (Substring(id._entityName), id.isTemporaryID, id._number) }
    init(_ key: String) {
        guard let slash = key.utf8.lastIndex(of: 47) else { (entity, isTemporary, number) = (Substring(key), false, 0); return }
        let tail = key[key.index(after: slash)...]
        (entity, isTemporary, number) = (key[..<slash], tail.utf8.first == 116, Int(tail.dropFirst()) ?? 0)
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.isTemporary != rhs.isTemporary { return rhs.isTemporary }
        if lhs.isTemporary || lhs.entity == rhs.entity { return lhs.number < rhs.number }
        return lhs.entity < rhs.entity
    }
}

extension Sequence {
    /// The elements in the order of a store. Each place is worked out once, not in every comparison.
    func _inStoreOrder(_ order: (Element) -> _CDOrder) -> [Element] {
        map { (order($0), $0) }.sorted { $0.0 < $1.0 }.map(\.1)
    }
}

/// An object's row: its persistent attributes and its relationships as keys.
func _cdRow(of object: NSManagedObject) -> _CDRow {
    var row: _CDRow = [:]
    for property in object.entity.properties where !property.isTransient {
        if let relationship = property as? NSRelationshipDescription {
            let targets = object._targets(relationship.name).filter { !$0.isDeleted }
            if relationship.isToMany {
                row[relationship.name] = _CDRef.many(targets.map(\.objectID._key), ordered: relationship.isOrdered)
            } else if let target = targets.first {
                row[relationship.name] = _CDRef.one(target.objectID._key)
            }
        } else if let value = object._values[property.name] {
            row[property.name] = value
        }
    }
    return row
}

// MARK: - Fetch requests

/// The types of a fetch request's results.
public enum NSFetchRequestResultType: UInt, Sendable {
    case managedObjectResultType = 0
    case managedObjectIDResultType = 1
    case dictionaryResultType = 2
    case countResultType = 4
}

public enum NSPersistentStoreRequestType: UInt, Sendable {
    case fetchRequestType = 1, saveRequestType, batchInsertRequestType = 5, batchUpdateRequestType = 6, batchDeleteRequestType = 7
}

/// The criteria used to retrieve data from or save data to a persistent store.
open class NSPersistentStoreRequest: @unchecked Sendable {
    public var affectedStores: [NSPersistentStore]?
    open var requestType: NSPersistentStoreRequestType { .fetchRequestType }
    public init() {}
}

/// A description of search criteria used to retrieve data from a persistent store.
open class NSFetchRequest<ResultType>: NSPersistentStoreRequest, CustomStringConvertible, @unchecked Sendable {
    public var entityName: String?
    private var _entity: NSEntityDescription?
    public var entity: NSEntityDescription? {
        get { _entity }
        set { _entity = newValue; if let name = newValue?.name { entityName = name } }
    }
    public var predicate: NSPredicate?
    public var sortDescriptors: [NSSortDescriptor]?
    public var fetchLimit = 0
    public var fetchOffset = 0
    public var fetchBatchSize = 0
    public var includesSubentities = true
    public var includesPendingChanges = true
    public var includesPropertyValues = true
    public var returnsObjectsAsFaults = true
    public var shouldRefreshRefetchedObjects = false
    public var returnsDistinctResults = false
    public var resultType: NSFetchRequestResultType = .managedObjectResultType
    public var relationshipKeyPathsForPrefetching: [String]?
    public var propertiesToFetch: [Any]?
    public var propertiesToGroupBy: [Any]?
    public var havingPredicate: NSPredicate?

    public override init() { super.init() }

    public convenience init(entityName: String) {
        self.init()
        self.entityName = entityName
        _entity = _CDModelRegistry.entity(named: entityName)
    }

    /// Fetches in the context whose block this runs in, or else in the app's main-queue context.
    public func execute() throws -> [ResultType] {
        guard let context = NSManagedObjectContext._running ?? NSManagedObjectContext._vphoneMain else { fatalError("vphone: NSFetchRequest.execute() found no main-queue context") }
        return try context.fetch(self)
    }

    open override var requestType: NSPersistentStoreRequestType { .fetchRequestType }

    open var description: String {
        "<NSFetchRequest: entity: \(entityName ?? "?"), predicate: (\(predicate?.predicateFormat ?? "nil")); sortDescriptors: \(sortDescriptors ?? []); limit: \(fetchLimit)>"
    }
}

/// A description of a column a dictionary fetch returns.
open class NSExpressionDescription: NSPropertyDescription, @unchecked Sendable {
    public var expression: NSExpression?
    public var expressionResultType: NSAttributeType = .undefinedAttributeType
    public override init() { super.init() }

    /// Whether the column is one value for many objects.
    var _sumsUp: Bool {
        guard case .function(let name, _)? = expression?.kind else { return false }
        return ["sum:", "count:", "min:", "max:", "average:"].contains(name.lowercased())
    }

    func _value(of objects: [NSManagedObject]) -> Any? {
        guard case .function(let name, let arguments)? = expression?.kind, _sumsUp, let argument = arguments.first else {
            return objects.first.flatMap { _cdUnwrap(expression?._value($0, variables: [:])) }
        }
        let values = objects.compactMap { _cdUnwrap(argument._value($0, variables: [:])) }
        let result: Any?
        switch name.lowercased() {
        case "count:": return values.count
        case "min:": result = values.min { _cdCompare($0, $1) == .orderedAscending }
        case "max:": result = values.max { _cdCompare($0, $1) == .orderedAscending }
        default: result = _cdFunction(name, [values])
        }
        if expressionResultType._isInteger, let number = _cdDouble(result) { return Int(number) }
        return result
    }
}

/// The name of a property that a request names by text or by its description.
func _cdPropertyName(_ property: Any) -> String? { property as? String ?? (property as? NSPropertyDescription)?.name }

/// The result of a store request.
open class NSPersistentStoreResult: @unchecked Sendable {
    public init() {}
}

/// The result of a fetch run as a store request.
open class NSAsynchronousFetchResult: NSPersistentStoreResult, @unchecked Sendable {
    public let finalResult: [Any]?
    init(finalResult: [Any]?) { self.finalResult = finalResult; super.init() }
}

/// What a batch delete request returns.
public enum NSBatchDeleteRequestResultType: UInt, Sendable {
    case resultTypeStatusOnly = 0, resultTypeObjectIDs, resultTypeCount
}

/// A request that deletes objects in the persistent store without loading them into memory.
open class NSBatchDeleteRequest: NSPersistentStoreRequest, @unchecked Sendable {
    public let fetchRequest: NSFetchRequest<NSFetchRequestResult>?
    let objectIDs: [NSManagedObjectID]?
    public var resultType: NSBatchDeleteRequestResultType = .resultTypeStatusOnly

    public init(fetchRequest fetch: NSFetchRequest<NSFetchRequestResult>) {
        fetchRequest = fetch
        objectIDs = nil
        super.init()
    }

    public init(objectIDs objects: [NSManagedObjectID]) {
        fetchRequest = nil
        objectIDs = objects
        super.init()
    }

    open override var requestType: NSPersistentStoreRequestType { .batchDeleteRequestType }
}

/// The result of a batch delete: a status, the deleted IDs, or their count.
open class NSBatchDeleteResult: NSPersistentStoreResult, @unchecked Sendable {
    public let result: Any?
    init(result: Any?) { self.result = result; super.init() }
}

/// What a batch insert request returns.
public enum NSBatchInsertRequestResultType: UInt, Sendable {
    case statusOnly = 0, objectIDs, count
}

/// A request that inserts objects into the persistent store without a context holding them.
open class NSBatchInsertRequest: NSPersistentStoreRequest, @unchecked Sendable {
    public let entityName: String
    public let entity: NSEntityDescription?
    public var objectsToInsert: [[String: Any]]?
    /// Fills one object each time and returns true when there are no more.
    public var dictionaryHandler: ((NSMutableDictionary) -> Bool)?
    public var managedObjectHandler: ((NSManagedObject) -> Bool)?
    public var resultType: NSBatchInsertRequestResultType = .statusOnly

    private init(_ name: String, _ entity: NSEntityDescription?) {
        (entityName, self.entity) = (name, entity)
        super.init()
    }
    public convenience init(entity: NSEntityDescription, objects: [[String: Any]]) {
        self.init(entity.name ?? "", entity)
        objectsToInsert = objects
    }
    public convenience init(entity: NSEntityDescription, dictionaryHandler handler: @escaping (NSMutableDictionary) -> Bool) {
        self.init(entity.name ?? "", entity)
        dictionaryHandler = handler
    }
    public convenience init(entity: NSEntityDescription, managedObjectHandler handler: @escaping (NSManagedObject) -> Bool) {
        self.init(entity.name ?? "", entity)
        managedObjectHandler = handler
    }
    public convenience init(entityName: String, objects: [[String: Any]]) {
        self.init(entityName, nil)
        objectsToInsert = objects
    }
    public convenience init(entityName: String, dictionaryHandler handler: @escaping (NSMutableDictionary) -> Bool) {
        self.init(entityName, nil)
        dictionaryHandler = handler
    }

    open override var requestType: NSPersistentStoreRequestType { .batchInsertRequestType }
}

/// The result of a batch insert: a status, the new IDs, or their count.
open class NSBatchInsertResult: NSPersistentStoreResult, @unchecked Sendable {
    public let result: Any?
    init(result: Any?) { self.result = result; super.init() }
}

/// Named so that code can set a context's undo manager to nil.
public final class UndoManager { private init() {} }
