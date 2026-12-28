import Combine
@_spi(Storage) import CoreData
@_spi(Storage) import SwiftUI

private struct ContextKey: EnvironmentKey { static var defaultValue: ModelContext? { nil } }

extension EnvironmentValues {
    @MainActor private static let empty = try! ModelContainer(for: Schema([]), configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
    public var modelContext: ModelContext {
        get { self[ContextKey.self] ?? MainActor.assumeIsolated { Self.empty.mainContext } }
        set { self[ContextKey.self] = newValue }
    }
}

/// Makes a container once, when the view first shows.
private struct WithContainer: ViewModifier {
    final class Made {
        let container: ModelContainer?
        @MainActor init(_ types: [any PersistentModel.Type], _ inMemory: Bool, _ autosaves: Bool, _ setUp: (Result<ModelContainer, any Error>) -> Void) {
            let result = Result { try ModelContainer(for: Schema(types), configurations: [ModelConfiguration(isStoredInMemoryOnly: inMemory)]) }
            container = try? result.get()
            container?.mainContext.autosaveEnabled = autosaves
            setUp(result)
        }
    }
    let types: [any PersistentModel.Type], inMemory: Bool, autosaves: Bool
    let setUp: (Result<ModelContainer, any Error>) -> Void
    @State private var made: Made?

    func body(content: Content) -> some View {
        let now = made ?? Made(types, inMemory, autosaves, setUp)
        if made == nil { made = now }
        return content.environment(\.modelContext, now.container?.mainContext ?? EnvironmentValues().modelContext)
    }
}

extension View {
    public func modelContext(_ context: ModelContext) -> some View { environment(\.modelContext, context) }
    public func modelContainer(_ container: ModelContainer) -> some View { modelContext(container.mainContext) }
    public func modelContainer(
        for type: any PersistentModel.Type, inMemory: Bool = false, isAutosaveEnabled: Bool = true, isUndoEnabled: Bool = false,
        onSetup: @escaping (Result<ModelContainer, any Error>) -> Void = { _ in }
    ) -> some View { modelContainer(for: [type], inMemory: inMemory, isAutosaveEnabled: isAutosaveEnabled, isUndoEnabled: isUndoEnabled, onSetup: onSetup) }
    public func modelContainer(
        for types: [any PersistentModel.Type], inMemory: Bool = false, isAutosaveEnabled: Bool = true, isUndoEnabled: Bool = false,
        onSetup: @escaping (Result<ModelContainer, any Error>) -> Void = { _ in }
    ) -> some View { modifier(WithContainer(types: types, inMemory: inMemory, autosaves: isAutosaveEnabled, setUp: onSetup)) }
}

private struct StoredScene: Scene { let _window: Group }
extension Scene {
    @MainActor public func modelContext(_ context: ModelContext) -> some Scene { environment(\.modelContext, context) }
    @MainActor public func modelContainer(_ container: ModelContainer) -> some Scene { modelContext(container.mainContext) }
    @MainActor public func modelContainer(
        for type: any PersistentModel.Type, inMemory: Bool = false, isAutosaveEnabled: Bool = true, isUndoEnabled: Bool = false,
        onSetup: @escaping (Result<ModelContainer, any Error>) -> Void = { _ in }
    ) -> some Scene { modelContainer(for: [type], inMemory: inMemory, isAutosaveEnabled: isAutosaveEnabled, isUndoEnabled: isUndoEnabled, onSetup: onSetup) }
    @MainActor public func modelContainer(
        for types: [any PersistentModel.Type], inMemory: Bool = false, isAutosaveEnabled: Bool = true, isUndoEnabled: Bool = false,
        onSetup: @escaping (Result<ModelContainer, any Error>) -> Void = { _ in }
    ) -> some Scene {
        StoredScene(_window: Group { _window.modelContainer(for: types, inMemory: inMemory, isAutosaveEnabled: isAutosaveEnabled, onSetup: onSetup) })
    }
}

final class QueryBox: Combine.ObservableObject, @unchecked Sendable {
    private weak var watched: NSManagedObjectContext?
    private var stop: (() -> Void)?
    private var results: Any?
    private var isStale = true
    private(set) var failure: (any Error)?

    /// An action still reads what the last body saw.
    @MainActor func models<T>(_ descriptor: FetchDescriptor<T>, in context: ModelContext, isNew: Bool) -> [T] {
        if watched !== context.objects {
            stop?()
            (watched, isStale) = (context.objects, true)
            stop = context.objects._observe { [weak self] onMain in
                if onMain { self?.change() } else { Task { @MainActor in self?.change() } }
            }
        }
        if let results = results as? [T], !isBuildingView || !isStale && !isNew { return results }
        var found: [T] = []
        do { (found, failure) = (try context.fetch(descriptor), nil) } catch { failure = error }
        (results, isStale) = (found, false)
        return found
    }

    private func change() {
        isStale = true
        objectWillChange.send()
    }

    deinit { stop?() }
}

@MainActor @propertyWrapper public struct Query<Element: PersistentModel, Result: Collection> where Result.Element == Element {
    @Environment(\.modelContext) public var modelContext
    @StateObject private var box = QueryBox()
    private let descriptor: FetchDescriptor<Element>
    private let once = Once()
    private final class Once { var isRead = false }

    /// Out here, so that `@Query var items: [Item]` finds it.
    public init() { descriptor = FetchDescriptor() }

    public var wrappedValue: Result {
        defer { once.isRead = true }
        return box.models(descriptor, in: modelContext, isNew: !once.isRead) as! Result
    }
    public var fetchError: (any Error)? { box.failure }
}

/// The results change at once, without the animation.
extension Query where Result == [Element] {
    public init(animation: Animation) { self.init() }
    public init(transaction: Transaction) { self.init() }
    public init(_ descriptor: FetchDescriptor<Element>, transaction: Transaction? = nil) { self.descriptor = descriptor }
    public init(_ descriptor: FetchDescriptor<Element>, animation: Animation) { self.init(descriptor) }
    public init(filter: Predicate<Element>? = nil, sort descriptors: [Foundation.SortDescriptor<Element>] = [], transaction: Transaction? = nil) {
        self.init(FetchDescriptor(predicate: filter, sortBy: descriptors))
    }
    public init(filter: Predicate<Element>? = nil, sort descriptors: [Foundation.SortDescriptor<Element>] = [], animation: Animation) {
        self.init(filter: filter, sort: descriptors)
    }
    public init<Value: Comparable>(
        filter: Predicate<Element>? = nil, sort path: any KeyPath<Element, Value> & Sendable, order: SortOrder = .forward, transaction: Transaction? = nil
    ) { self.init(filter: filter, sort: [Foundation.SortDescriptor(path, order: order)]) }
    public init<Value: Comparable>(
        filter: Predicate<Element>? = nil, sort path: any KeyPath<Element, Value?> & Sendable, order: SortOrder = .forward, transaction: Transaction? = nil
    ) { self.init(filter: filter, sort: [Foundation.SortDescriptor(path, order: order)]) }
    public init<Value: Comparable>(
        filter: Predicate<Element>? = nil, sort path: any KeyPath<Element, Value> & Sendable, order: SortOrder = .forward, animation: Animation
    ) { self.init(filter: filter, sort: path, order: order) }
    public init<Value: Comparable>(
        filter: Predicate<Element>? = nil, sort path: any KeyPath<Element, Value?> & Sendable, order: SortOrder = .forward, animation: Animation
    ) { self.init(filter: filter, sort: path, order: order) }
}
