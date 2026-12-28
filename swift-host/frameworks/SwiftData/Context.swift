import CoreData

public struct ModelConfiguration: Sendable {
    public let name: String
    public let isStoredInMemoryOnly: Bool
    public init(_ name: String? = nil, schema: Schema? = nil, isStoredInMemoryOnly: Bool = false, allowsSave: Bool = true) {
        (self.name, self.isStoredInMemoryOnly) = (name ?? "default", isStoredInMemoryOnly)
    }
}

public final class ModelContainer: @unchecked Sendable {
    public let schema: Schema
    let container: NSPersistentContainer
    @MainActor public private(set) lazy var mainContext = ModelContext(container.viewContext, of: self)

    public convenience init(for types: any PersistentModel.Type..., configurations: ModelConfiguration...) throws {
        try self.init(for: Schema(types), configurations: configurations)
    }

    public init(for schema: Schema, configurations: [ModelConfiguration] = []) throws {
        self.schema = schema
        let configuration = configurations.first ?? ModelConfiguration()
        let model = NSManagedObjectModel()
        model.entities = Entities.related(to: schema.types).map(Entities.entity(for:))
        container = NSPersistentContainer(name: configuration.name, managedObjectModel: model)
        if configuration.isStoredInMemoryOnly {
            let description = NSPersistentStoreDescription()
            description.type = NSInMemoryStoreType
            container.persistentStoreDescriptions = [description]
        }
        var failure: (any Error)?
        container.loadPersistentStores { _, error in failure = failure ?? error }
        if let failure { throw failure }
        container.viewContext.mergePolicy = NSMergePolicy.mergeByPropertyObjectTrump
    }
}

public struct FetchDescriptor<T: PersistentModel> {
    public var predicate: Predicate<T>?
    public var sortBy: [Foundation.SortDescriptor<T>]
    public var fetchLimit: Int?
    public var fetchOffset: Int?
    public init(predicate: Predicate<T>? = nil, sortBy: [Foundation.SortDescriptor<T>] = []) { (self.predicate, self.sortBy) = (predicate, sortBy) }
}

public final class ModelContext: @unchecked Sendable {
    public let container: ModelContainer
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

    public var hasChanges: Bool { objects.hasChanges }
    public func insert<T: PersistentModel>(_ model: T) {
        let object = model._$backing.object(for: model)
        objects.insert(object)
        object.join(objects)
    }
    public func delete<T: PersistentModel>(_ model: T) { objects.delete(model._$backing.object(for: model)) }
    public func save() throws { try objects.save() }
    public func rollback() { objects.rollback() }

    public func fetch<T: PersistentModel>(_ descriptor: FetchDescriptor<T>) throws -> [T] {
        let request = NSFetchRequest<NSManagedObject>()
        request.entity = Entities.entity(for: T.self)
        var models = try objects.fetch(request).map { ($0 as! ModelObject).model as! T }
        if let predicate = descriptor.predicate { models = try models.filter { try predicate.evaluate($0) } }
        if !descriptor.sortBy.isEmpty { models.sort(using: descriptor.sortBy) }
        if let offset = descriptor.fetchOffset { models = Array(models.dropFirst(offset)) }
        return descriptor.fetchLimit.map { Array(models.prefix($0)) } ?? models
    }
    public func fetchCount<T: PersistentModel>(_ descriptor: FetchDescriptor<T>) throws -> Int { try fetch(descriptor).count }
}
