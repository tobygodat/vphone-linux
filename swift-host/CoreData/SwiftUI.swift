// SwiftUI's Core Data integration: `@FetchRequest` and `@SectionedFetchRequest` over the
// environment's `managedObjectContext`. A fetch request refetches after every change the context
// sees (an insert, a property set, a save, another context's save), as Apple's does through a
// fetched results controller. Its results are the ones fetched for the view's latest body: an
// action that inserts an object and then reads the results still sees the earlier ones until the
// view updates, as on Apple platforms (`"Note \(notes.count + 1)"` after an insert names the new
// note 1, not 2).

@_spi(Storage) import SwiftUI
import Combine

// MARK: - The environment

extension EnvironmentValues {
    /// The context `@FetchRequest` reads (`.environment(\.managedObjectContext, ...)`); without
    /// one, a context over an empty in-memory store.
    public var managedObjectContext: NSManagedObjectContext {
        get { self[_ManagedObjectContextKey.self] ?? _ManagedObjectContextKey.fallback }
        set { self[_ManagedObjectContextKey.self] = newValue }
    }
}

struct _ManagedObjectContextKey: EnvironmentKey {
    static let defaultValue: NSManagedObjectContext? = nil

    nonisolated(unsafe) private static var fallbackContext: NSManagedObjectContext?
    static var fallback: NSManagedObjectContext {
        if let fallbackContext { return fallbackContext }
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: NSManagedObjectModel())
        _ = try? coordinator.addPersistentStore(ofType: NSInMemoryStoreType, configurationName: nil, at: nil)
        let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        fallbackContext = context
        return context
    }
}

// MARK: - The subscription

/// What a fetch request keeps across body evaluations: its subscription to the context, and the
/// predicate and sort descriptors set through its results (`nsPredicate`, `nsSortDescriptors`).
final class _FetchBox: Combine.ObservableObject, @unchecked Sendable {
    private var stop: (() -> Void)?
    private weak var watched: NSManagedObjectContext?
    /// The request the view last made (its predicate and sort descriptors, as text): a new one
    /// drops the overrides set through the results.
    private var signature: String?
    var predicateOverride: NSPredicate??
    var sortOverride: [NSSortDescriptor]?
    /// The section identifier set through sectioned results (`sectionIdentifier`).
    var sectionOverride: AnyKeyPath?
    /// The results fetched for the view's latest body (`[Result]`), until the next update.
    private var snapshot: Any?
    /// The request behind the snapshot, and whether something has changed since.
    private var fetched: AnyObject?
    private var isStale = false
    /// Whether a changed object is neither in the results nor matched by the request.
    private var ignores: ((NSManagedObject) -> Bool)?

    init() {}

    func watch(_ context: NSManagedObjectContext) {
        guard watched !== context else { return }
        stop?()
        watched = context
        stop = context._observe { [weak self] onMain in
            guard let self else { return }
            if onMain, let object = self.watched?._changing, self.ignores?(object) == true { return }
            if onMain { self.change() }
            else { Task { @MainActor in self.change() } }
        }
    }

    /// The view runs again, and its body fetches then.
    func change() {
        isStale = true
        objectWillChange.send()
    }

    func adopt<T>(_ request: NSFetchRequest<T>) {
        // The descriptors by their key paths where they have them: a key path's key resolves
        // through the model registry, which a first fetch may fill, so a descriptor's `key` can
        // read differently before and after it, and an override set in between would be lost.
        let sorts = (request.sortDescriptors ?? []).map { "\($0.keyPath.map { "\($0)" } ?? $0.key ?? "self") \($0.ascending)" }
        let new = "\(request.entityName ?? "")|\(request.predicate?.predicateFormat ?? "")|\(sorts)"
        if signature != new {
            signature = new
            predicateOverride = nil
            sortOverride = nil
            sectionOverride = nil
        }
    }

    func predicate<T>(_ request: NSFetchRequest<T>) -> NSPredicate? {
        if let predicateOverride { return predicateOverride }
        return request.predicate
    }

    func sortDescriptors<T>(_ request: NSFetchRequest<T>) -> [NSSortDescriptor] { sortOverride ?? request.sortDescriptors ?? [] }

    func setPredicate(_ predicate: NSPredicate?) {
        predicateOverride = .some(predicate)
        change()
    }

    func setSortDescriptors(_ descriptors: [NSSortDescriptor]) {
        sortOverride = descriptors
        change()
    }

    func setSectionIdentifier(_ keyPath: AnyKeyPath) {
        sectionOverride = keyPath
        change()
    }

    /// The section identifier: the one set through the results, else the request's.
    func sectionIdentifier<Root, Value>(_ initial: KeyPath<Root, Value>) -> KeyPath<Root, Value> {
        sectionOverride as? KeyPath<Root, Value> ?? initial
    }

    /// Fetches the request's results for the body about to be evaluated.
    func refresh<T>(_ request: NSFetchRequest<T>, in context: NSManagedObjectContext) {
        watch(context)
        // The entity first: the fetch would name it, and a request whose name changed between
        // two updates reads as a new one, which drops the overrides set through the results.
        resolveEntity(request, in: context)
        adopt(request)
        let results = fetch(request, in: context)
        snapshot = results
        (fetched, isStale) = (request, false)
        let entity = request.entity, name = request.entity?.name ?? request.entityName
        let shown = Set(results.compactMap { ($0 as? NSManagedObject).map(ObjectIdentifier.init) })
        ignores = { [weak self] object in
            guard let self, !shown.contains(ObjectIdentifier(object)) else { return false }
            var kind: NSEntityDescription? = object.entity
            while let now = kind, now !== entity, now.name != name { kind = now.superentity }
            if kind == nil { return true }
            if object.isDeleted { return true }
            guard let predicate = self.predicate(request) else { return false }
            return !predicate.evaluate(with: object)
        }
    }

    /// The results for the view that is being built. An action still reads those of the last build.
    @MainActor func results<T>(_ request: NSFetchRequest<T>, in context: NSManagedObjectContext) -> [T] {
        if let snapshot = snapshot as? [T], !isBuildingView || !isStale && fetched === request && watched === context { return snapshot }
        refresh(request, in: context)
        return snapshot as? [T] ?? []
    }

    /// Names the entity of a request made with none (`@FetchRequest(sortDescriptors:)` on a
    /// managed object class): the class's entity in the context's model.
    private func resolveEntity<T>(_ request: NSFetchRequest<T>, in context: NSManagedObjectContext) {
        if request.entity == nil, request.entityName == nil, let type = T.self as? NSManagedObject.Type {
            request.entity = type._entity(in: context)
        }
    }

    /// The request's results in the context, with the overrides applied.
    func fetch<T>(_ request: NSFetchRequest<T>, in context: NSManagedObjectContext) -> [T] {
        resolveEntity(request, in: context)
        let saved = (request.predicate, request.sortDescriptors)
        request.predicate = predicate(request)
        request.sortDescriptors = sortDescriptors(request)
        defer { (request.predicate, request.sortDescriptors) = saved }
        do { return try context.fetch(request) } catch {
            print("FetchRequest: \(error)")
            return []
        }
    }

    deinit { stop?() }
}

// MARK: - FetchRequest

/// A property wrapper type that retrieves entities from a Core Data persistent store.
@MainActor
@propertyWrapper
public struct FetchRequest<Result: NSFetchRequestResult> {
    @Environment(\.managedObjectContext) private var context
    @StateObject private var box = _FetchBox()
    private let request: NSFetchRequest<Result>
    private let animation: Animation?

    /// The fetched results of the fetch request.
    public var wrappedValue: FetchedResults<Result> {
        FetchedResults(results: box.results(request, in: context), box: box, request: request)
    }

    /// The request's configuration, as a binding (`$items.nsPredicate`).
    public var projectedValue: Binding<Configuration> {
        let box = self.box
        let request = self.request
        return Binding(
            get: { Configuration(nsPredicate: box.predicate(request), nsSortDescriptors: box.sortDescriptors(request)) },
            set: { configuration in
                box.predicateOverride = .some(configuration.nsPredicate)
                box.sortOverride = configuration.nsSortDescriptors
                box.change()
            }
        )
    }

    /// The request's predicate and sort descriptors.
    public struct Configuration {
        public var nsPredicate: NSPredicate?
        public var nsSortDescriptors: [NSSortDescriptor]
    }

    /// A request for the entity's objects, sorted and filtered.
    public init(entity: NSEntityDescription, sortDescriptors: [NSSortDescriptor], predicate: NSPredicate? = nil, animation: Animation? = nil) {
        let request = NSFetchRequest<Result>()
        request.entity = entity
        request.sortDescriptors = sortDescriptors
        request.predicate = predicate
        self.request = request
        self.animation = animation
    }

    /// A request made from a fetch request.
    public init(fetchRequest: NSFetchRequest<Result>, animation: Animation? = nil) {
        request = fetchRequest
        self.animation = animation
    }

    public init(fetchRequest: NSFetchRequest<Result>, transaction: Transaction) {
        request = fetchRequest
        animation = transaction.animation
    }
}

extension FetchRequest where Result: NSManagedObject {
    /// A request for the objects of `Result`'s entity, sorted and filtered.
    public init(sortDescriptors: [NSSortDescriptor], predicate: NSPredicate? = nil, animation: Animation? = nil) {
        let request = NSFetchRequest<Result>()
        request.sortDescriptors = sortDescriptors
        request.predicate = predicate
        self.init(fetchRequest: request, animation: animation)
    }
}

/// A collection of results retrieved from a Core Data persistent store.
public struct FetchedResults<Result: NSFetchRequestResult>: RandomAccessCollection {
    public typealias Element = Result
    public typealias Index = Int
    public typealias Indices = Range<Int>
    public typealias Iterator = IndexingIterator<FetchedResults<Result>>
    public typealias SubSequence = Slice<FetchedResults<Result>>

    let results: [Result]
    let box: _FetchBox?
    let request: NSFetchRequest<Result>?

    init(results: [Result], box: _FetchBox?, request: NSFetchRequest<Result>?) {
        self.results = results
        self.box = box
        self.request = request
    }

    public var startIndex: Int { results.startIndex }
    public var endIndex: Int { results.endIndex }
    public subscript(position: Int) -> Result { results[position] }

    /// The request's predicate; setting it refetches.
    public var nsPredicate: NSPredicate? {
        get { request.flatMap { box?.predicate($0) } }
        nonmutating set { box?.setPredicate(newValue) }
    }

    /// The request's sort descriptors; setting them refetches.
    public var nsSortDescriptors: [NSSortDescriptor] {
        get { request.flatMap { box?.sortDescriptors($0) } ?? [] }
        nonmutating set { box?.setSortDescriptors(newValue) }
    }
}

// MARK: - SectionedFetchRequest

/// A property wrapper type that retrieves entities, grouped into sections, from a Core Data
/// persistent store.
@MainActor
@propertyWrapper
public struct SectionedFetchRequest<SectionIdentifier: Hashable, Result: NSFetchRequestResult> {
    @Environment(\.managedObjectContext) private var context
    @StateObject private var box = _FetchBox()
    private let request: NSFetchRequest<Result>
    private let section: KeyPath<Result, SectionIdentifier>
    private let animation: Animation?

    /// The fetched results, by section.
    public var wrappedValue: SectionedFetchResults<SectionIdentifier, Result> {
        SectionedFetchResults(results: box.results(request, in: context), sectionIdentifier: box.sectionIdentifier(section), box: box, request: request)
    }

    /// The request's configuration, as a binding (`$items.sectionIdentifier`).
    public var projectedValue: Binding<Configuration> {
        let box = self.box
        let request = self.request
        let section = self.section
        return Binding(
            get: {
                Configuration(sectionIdentifier: box.sectionIdentifier(section), nsPredicate: box.predicate(request),
                              nsSortDescriptors: box.sortDescriptors(request))
            },
            set: { configuration in
                box.predicateOverride = .some(configuration.nsPredicate)
                box.sortOverride = configuration.nsSortDescriptors
                box.sectionOverride = configuration.sectionIdentifier
                box.change()
            }
        )
    }

    /// The request's section identifier, predicate and sort descriptors.
    public struct Configuration {
        public var sectionIdentifier: KeyPath<Result, SectionIdentifier>
        public var nsPredicate: NSPredicate?
        public var nsSortDescriptors: [NSSortDescriptor]
    }

    public init(fetchRequest: NSFetchRequest<Result>, sectionIdentifier: KeyPath<Result, SectionIdentifier>, animation: Animation? = nil) {
        request = fetchRequest
        section = sectionIdentifier
        self.animation = animation
    }

    public init(fetchRequest: NSFetchRequest<Result>, sectionIdentifier: KeyPath<Result, SectionIdentifier>, transaction: Transaction) {
        self.init(fetchRequest: fetchRequest, sectionIdentifier: sectionIdentifier, animation: transaction.animation)
    }

    public init(entity: NSEntityDescription, sectionIdentifier: KeyPath<Result, SectionIdentifier>, sortDescriptors: [NSSortDescriptor], predicate: NSPredicate? = nil, animation: Animation? = nil) {
        let request = NSFetchRequest<Result>()
        request.entity = entity
        request.sortDescriptors = sortDescriptors
        request.predicate = predicate
        self.init(fetchRequest: request, sectionIdentifier: sectionIdentifier, animation: animation)
    }
}

extension SectionedFetchRequest where Result: NSManagedObject {
    public init(sectionIdentifier: KeyPath<Result, SectionIdentifier>, sortDescriptors: [NSSortDescriptor], predicate: NSPredicate? = nil, animation: Animation? = nil) {
        let request = NSFetchRequest<Result>()
        request.sortDescriptors = sortDescriptors
        request.predicate = predicate
        self.init(fetchRequest: request, sectionIdentifier: sectionIdentifier, animation: animation)
    }
}

/// A collection of results retrieved from a Core Data store, grouped into sections.
public struct SectionedFetchResults<SectionIdentifier: Hashable, Result: NSFetchRequestResult>: RandomAccessCollection {
    /// A collection of fetched results that share a section identifier.
    public struct Section: Identifiable, RandomAccessCollection {
        public typealias ID = SectionIdentifier
        public typealias Element = Result
        public typealias Index = Int
        public typealias Indices = Range<Int>
        public typealias Iterator = IndexingIterator<SectionedFetchResults<SectionIdentifier, Result>.Section>
        public typealias SubSequence = Slice<SectionedFetchResults<SectionIdentifier, Result>.Section>

        public let id: SectionIdentifier
        let elements: [Result]
        public var startIndex: Int { elements.startIndex }
        public var endIndex: Int { elements.endIndex }
        public subscript(position: Int) -> Result { elements[position] }
    }

    public typealias Element = Section
    public typealias Index = Int
    public typealias Indices = Range<Int>
    public typealias Iterator = IndexingIterator<SectionedFetchResults<SectionIdentifier, Result>>
    public typealias SubSequence = Slice<SectionedFetchResults<SectionIdentifier, Result>>

    let sections: [Section]
    let section: KeyPath<Result, SectionIdentifier>
    let box: _FetchBox?
    let request: NSFetchRequest<Result>?

    init(results: [Result], sectionIdentifier: KeyPath<Result, SectionIdentifier>, box: _FetchBox?, request: NSFetchRequest<Result>?) {
        var order: [SectionIdentifier] = []
        var grouped: [SectionIdentifier: [Result]] = [:]
        for result in results {
            let id = result[keyPath: sectionIdentifier]
            if grouped[id] == nil { order.append(id) }
            grouped[id, default: []].append(result)
        }
        sections = order.map { Section(id: $0, elements: grouped[$0] ?? []) }
        section = sectionIdentifier
        self.box = box
        self.request = request
    }

    public var startIndex: Int { sections.startIndex }
    public var endIndex: Int { sections.endIndex }
    public subscript(position: Int) -> Section { sections[position] }

    /// The key path the results are grouped by; setting it regroups them.
    public var sectionIdentifier: KeyPath<Result, SectionIdentifier> {
        get { section }
        nonmutating set { box?.setSectionIdentifier(newValue) }
    }

    public var nsPredicate: NSPredicate? {
        get { request.flatMap { box?.predicate($0) } }
        nonmutating set { box?.setPredicate(newValue) }
    }

    public var nsSortDescriptors: [NSSortDescriptor] {
        get { request.flatMap { box?.sortDescriptors($0) } ?? [] }
        nonmutating set { box?.setSortDescriptors(newValue) }
    }
}
