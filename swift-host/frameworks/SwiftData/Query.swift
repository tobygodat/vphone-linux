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

extension View {
    public func modelContext(_ context: ModelContext) -> some View { environment(\.modelContext, context) }
    public func modelContainer(_ container: ModelContainer) -> some View { modelContext(container.mainContext) }
}
extension Scene {
    @MainActor public func modelContext(_ context: ModelContext) -> some Scene { environment(\.modelContext, context) }
    @MainActor public func modelContainer(_ container: ModelContainer) -> some Scene { modelContext(container.mainContext) }
}

final class QueryBox: Combine.ObservableObject, @unchecked Sendable {
    private weak var watched: NSManagedObjectContext?
    private var stop: (() -> Void)?
    private var results: Any?
    private var isStale = true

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
        let found = (try? context.fetch(descriptor)) ?? []
        (results, isStale) = (found, false)
        return found
    }

    private func change() {
        isStale = true
        objectWillChange.send()
    }

    deinit { stop?() }
}

@MainActor @propertyWrapper public struct Query<Element: PersistentModel, Result> {
    @Environment(\.modelContext) public var modelContext
    @StateObject private var box = QueryBox()
    private let descriptor: FetchDescriptor<Element>
    private let id = Once()
    private final class Once { var isRead = false }

    public var wrappedValue: Result {
        defer { id.isRead = true }
        return box.models(descriptor, in: modelContext, isNew: !id.isRead) as! Result
    }
}

extension Query where Result == [Element] {
    public init(_ descriptor: FetchDescriptor<Element>, animation: Animation? = nil) { self.descriptor = descriptor }
    public init(filter: Predicate<Element>? = nil, sort descriptors: [Foundation.SortDescriptor<Element>] = [], animation: Animation? = nil) {
        self.init(FetchDescriptor(predicate: filter, sortBy: descriptors))
    }
    public init<Value: Comparable>(
        filter: Predicate<Element>? = nil, sort path: any KeyPath<Element, Value> & Sendable, order: SortOrder = .forward, animation: Animation? = nil
    ) { self.init(filter: filter, sort: [Foundation.SortDescriptor(path, order: order)]) }
    public init<Value: Comparable>(
        filter: Predicate<Element>? = nil, sort path: any KeyPath<Element, Value?> & Sendable, order: SortOrder = .forward, animation: Animation? = nil
    ) { self.init(filter: filter, sort: [Foundation.SortDescriptor(path, order: order)]) }
}
