@_spi(Storage) import CoreData

public struct ModelConfiguration: Identifiable, Hashable, Sendable {
    public struct CloudKitDatabase: Hashable, Sendable {
        let name: String?
        public static let automatic = Self(name: nil), none = Self(name: "")
        public static func `private`(_ name: String) -> Self { Self(name: name) }
    }
    public struct GroupContainer: Hashable, Sendable {
        let name: String?
        public static let automatic = Self(name: nil), none = Self(name: "")
        public static func identifier(_ name: String) -> Self { Self(name: name) }
    }

    public let name: String, url: URL
    public let isStoredInMemoryOnly: Bool, allowsSave: Bool
    public let groupContainer: GroupContainer
    /// Nothing is sent to iCloud: the store stays on the device.
    public let cloudKitDatabase: CloudKitDatabase
    public var schema: Schema?
    public var id: URL { url }
    public var groupAppContainerIdentifier: String? { groupContainer.name.flatMap { $0.isEmpty ? nil : $0 } }
    public var cloudKitContainerIdentifier: String? { cloudKitDatabase.name.flatMap { $0.isEmpty ? nil : $0 } }

    public init(isStoredInMemoryOnly: Bool = false) { self.init(nil, isStoredInMemoryOnly: isStoredInMemoryOnly) }
    public init(for types: any PersistentModel.Type..., isStoredInMemoryOnly: Bool = false) {
        self.init(nil, schema: Schema(types), isStoredInMemoryOnly: isStoredInMemoryOnly)
    }
    public init(
        _ name: String? = nil, schema: Schema? = nil, isStoredInMemoryOnly: Bool = false, allowsSave: Bool = true,
        groupContainer: GroupContainer = .automatic, cloudKitDatabase: CloudKitDatabase = .automatic
    ) {
        (self.name, self.schema, self.allowsSave) = (name ?? "default", schema, allowsSave)
        (self.isStoredInMemoryOnly, self.groupContainer, self.cloudKitDatabase) = (isStoredInMemoryOnly, groupContainer, cloudKitDatabase)
        url = isStoredInMemoryOnly ? URL(fileURLWithPath: "/dev/null") : NSPersistentContainer.defaultDirectoryURL().appendingPathComponent("\(self.name).store")
    }
    public init(_ name: String? = nil, schema: Schema? = nil, url: URL, allowsSave: Bool = true, cloudKitDatabase: CloudKitDatabase = .automatic) {
        (self.name, self.schema, self.url, self.allowsSave) = (name ?? url.deletingPathExtension().lastPathComponent, schema, url, allowsSave)
        (isStoredInMemoryOnly, groupContainer, self.cloudKitDatabase) = (url.path == "/dev/null", .automatic, cloudKitDatabase)
    }
}

public final class ModelContainer: Equatable, @unchecked Sendable {
    public let schema: Schema
    public let configurations: Set<ModelConfiguration>
    public let migrationPlan: (any SchemaMigrationPlan.Type)?
    let container: NSPersistentContainer
    @MainActor public private(set) lazy var mainContext = {
        let context = ModelContext(container.viewContext, of: self)
        context.savesByItself()
        return context
    }()

    public convenience init(
        for types: any PersistentModel.Type..., migrationPlan: (any SchemaMigrationPlan.Type)? = nil, configurations: ModelConfiguration...
    ) throws {
        try self.init(for: Schema(types), migrationPlan: migrationPlan, configurations: configurations)
    }
    public convenience init(
        for schema: Schema, migrationPlan: (any SchemaMigrationPlan.Type)? = nil, configurations: ModelConfiguration...
    ) throws {
        try self.init(for: schema, migrationPlan: migrationPlan, configurations: configurations)
    }
    /// Several configurations share the first one's store. A store starts empty in every run, so a migration plan has nothing to do.
    public init(for schema: Schema, migrationPlan: (any SchemaMigrationPlan.Type)? = nil, configurations: [ModelConfiguration]) throws {
        let configuration = configurations.first ?? ModelConfiguration()
        (self.schema, self.migrationPlan, self.configurations) = (schema, migrationPlan, Set(configurations.isEmpty ? [configuration] : configurations))
        let model = NSManagedObjectModel()
        model.entities = Entities.related(to: schema.types).map(Entities.entity(for:))
        container = NSPersistentContainer(name: configuration.name, managedObjectModel: model)
        let description = NSPersistentStoreDescription(url: configuration.url)
        if configuration.isStoredInMemoryOnly { description.type = NSInMemoryStoreType }
        description.isReadOnly = !configuration.allowsSave
        container.persistentStoreDescriptions = [description]
        var failure: (any Error)?
        container.loadPersistentStores { _, error in failure = failure ?? error }
        if let failure { throw failure }
        container.viewContext.mergePolicy = NSMergePolicy.mergeByPropertyObjectTrump
    }

    public static func == (a: ModelContainer, b: ModelContainer) -> Bool { a === b }

    @MainActor public func deleteAllData() {
        for type in Entities.related(to: schema.types) { try? mainContext.delete(all: type) }
        try? mainContext.save()
    }
    @MainActor public func erase() throws { deleteAllData() }
}

public struct FetchDescriptor<T: PersistentModel> {
    public var predicate: Predicate<T>?
    public var sortBy: [Foundation.SortDescriptor<T>]
    public var fetchLimit: Int?, fetchOffset: Int?
    public var includePendingChanges = true
    /// These only make Apple's fetches faster.
    public var propertiesToFetch: [PartialKeyPath<T>] = [], relationshipKeyPathsForPrefetching: [PartialKeyPath<T>] = []
    public init(predicate: Predicate<T>? = nil, sortBy: [Foundation.SortDescriptor<T>] = []) { (self.predicate, self.sortBy) = (predicate, sortBy) }
}

public final class ModelContext: Equatable, @unchecked Sendable {
    public static let willSave = Notification.Name("ModelContextWillSave"), didSave = Notification.Name("ModelContextDidSave")

    public let container: ModelContainer
    public var autosaveEnabled = true
    public var author: String?
    let objects: NSManagedObjectContext

    init(_ objects: NSManagedObjectContext, of container: ModelContainer) {
        (self.objects, self.container) = (objects, container)
        objects.userInfo["SwiftData"] = Weak(self)
    }
    public convenience init(_ container: ModelContainer) {
        let context = container.container.newBackgroundContext()
        context.mergePolicy = NSMergePolicy.mergeByPropertyObjectTrump
        self.init(context, of: container)
    }

    private final class Weak { weak var context: ModelContext?; init(_ context: ModelContext) { self.context = context } }
    static func of(_ objects: NSManagedObjectContext) -> ModelContext? { (objects.userInfo["SwiftData"] as? Weak)?.context }
    public static func == (a: ModelContext, b: ModelContext) -> Bool { a === b }

    public var undoManager: UndoManager? {
        get { nil }
        set { if newValue != nil { fatalError("vphone: SwiftData undo is not available") } }
    }

    // MARK: Changes

    public var hasChanges: Bool { objects.hasChanges }
    public var insertedModelsArray: [any PersistentModel] { models(objects.insertedObjects) }
    public var changedModelsArray: [any PersistentModel] { models(objects.updatedObjects) }
    public var deletedModelsArray: [any PersistentModel] { models(objects.deletedObjects) }
    private func models(_ objects: Set<NSManagedObject>) -> [any PersistentModel] { objects.compactMap { ($0 as? ModelObject)?.model } }

    /// The model brings those it is related to.
    public func insert<T: PersistentModel>(_ model: T) {
        let object = model._$backing.object(for: model)
        objects.insert(object)
        object.join(objects)
    }
    public func delete<T: PersistentModel>(_ model: T) { objects.delete(model._$backing.object(for: model)) }
    public func delete<T: PersistentModel>(model: T.Type, where predicate: Predicate<T>? = nil, includeSubclasses: Bool = true) throws {
        for model in try fetch(FetchDescriptor(predicate: predicate)) { delete(model) }
    }
    func delete<T: PersistentModel>(all: T.Type) throws { try delete(model: all) }

    public func save() throws {
        guard objects.hasChanges else { return }
        NotificationCenter.default.post(name: Self.willSave, object: self)
        try objects.save()
        NotificationCenter.default.post(name: Self.didSave, object: self)
    }
    public func rollback() { objects.rollback() }
    public func processPendingChanges() { objects.processPendingChanges() }
    public func transaction(block: () throws -> Void) throws {
        try block()
        try save()
    }

    /// Recorded: iOS saves the main context between 10 and 20 seconds after a change.
    @MainActor fileprivate func savesByItself() {
        var isWaiting = false
        _ = objects._observe { [weak self] _ in
            if isWaiting { return }
            isWaiting = true
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(15))
                if let self, self.autosaveEnabled { try? self.save() }
                isWaiting = false
            }
        }
    }

    // MARK: Fetching

    /// Every model of the type is read, and Swift filters and sorts them.
    public func fetch<T: PersistentModel>(_ descriptor: FetchDescriptor<T>) throws -> [T] {
        let request = NSFetchRequest<NSManagedObject>()
        request.entity = Entities.entity(for: T.self)
        request.includesPendingChanges = descriptor.includePendingChanges
        var models = try objects.fetch(request).map { ($0 as! ModelObject).model as! T }
        if let predicate = descriptor.predicate { models = try models.filter { try predicate.evaluate($0) } }
        if !descriptor.sortBy.isEmpty { models.sort(using: descriptor.sortBy) }
        if let offset = descriptor.fetchOffset { models = Array(models.dropFirst(offset)) }
        return descriptor.fetchLimit.map { Array(models.prefix($0)) } ?? models
    }
    public func fetch<T: PersistentModel>(_ descriptor: FetchDescriptor<T>, batchSize: Int) throws -> [T] { try fetch(descriptor) }
    public func fetchCount<T: PersistentModel>(_ descriptor: FetchDescriptor<T>) throws -> Int { try fetch(descriptor).count }
    public func fetchIdentifiers<T: PersistentModel>(_ descriptor: FetchDescriptor<T>) throws -> [PersistentIdentifier] {
        try fetch(descriptor).map(\.persistentModelID)
    }
    public func enumerate<T: PersistentModel>(
        _ descriptor: FetchDescriptor<T>, batchSize: Int = 5000, allowEscapingMutations: Bool = false, block: (_ model: T) throws -> Void
    ) throws {
        for model in try fetch(descriptor) { try block(model) }
    }
    public func model(for id: PersistentIdentifier) -> any PersistentModel { (objects.object(with: id.object) as! ModelObject).model }
    public func registeredModel<T: PersistentModel>(for id: PersistentIdentifier) -> T? {
        (objects.registeredObject(for: id.object) as? ModelObject)?.model as? T
    }
}

// MARK: - Actors

@attached(member, names: named(modelExecutor), named(modelContainer), named(init))
@attached(extension, conformances: ModelActor)
public macro ModelActor() = #externalMacro(module: "SwiftDataMacros", type: "ModelActorMacro")

public protocol ModelExecutor: Executor { var modelContext: ModelContext { get } }
public protocol SerialModelExecutor: ModelExecutor, SerialExecutor {}

public protocol ModelActor: Actor {
    nonisolated var modelContainer: ModelContainer { get }
    nonisolated var modelExecutor: any ModelExecutor { get }
}
extension ModelActor {
    public var modelContext: ModelContext { modelExecutor.modelContext }
    public nonisolated var unownedExecutor: UnownedSerialExecutor { (modelExecutor as! any SerialModelExecutor).asUnownedSerialExecutor() }
    public subscript<T: PersistentModel>(id: PersistentIdentifier, as type: T.Type) -> T? { modelContext.model(for: id) as? T }
}

public final class DefaultSerialModelExecutor: SerialModelExecutor, @unchecked Sendable {
    public let modelContext: ModelContext
    private let queue = DispatchQueue(label: "ModelActor")
    public init(modelContext: ModelContext) { self.modelContext = modelContext }
    public func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job), executor = asUnownedSerialExecutor()
        queue.async { job.runSynchronously(on: executor) }
    }
    public func asUnownedSerialExecutor() -> UnownedSerialExecutor { UnownedSerialExecutor(ordinary: self) }
}
