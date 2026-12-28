// Foundation's `SortDescriptor` in Core Data apps: `@FetchRequest(sortDescriptors:
// [SortDescriptor(\.date, order: .reverse)])`, and `NSSortDescriptor(_:)` to turn one into the
// descriptor a fetch request sorts with. SwiftData declares the type (its `FetchDescriptor`
// sorts with it); an app that imports only CoreData names it through this alias.
import SwiftUI

/// A description of how to order values by one of their properties.
public typealias SortDescriptor<Compared> = Foundation.SortDescriptor<Compared>

extension NSSortDescriptor {
    /// The descriptor that orders as `sortDescriptor` does, named by its key path.
    public convenience init<Compared>(_ sortDescriptor: SortDescriptor<Compared>) {
        let forward = sortDescriptor.order == .forward
        self.init(keyPath: sortDescriptor.keyPath, rootType: Compared.self, ascending: forward) { a, b in
            guard let a = a as? Compared, let b = b as? Compared else { return false }
            // `compare` applies the order already; the descriptor applies `ascending` itself.
            return sortDescriptor.compare(forward ? a : b, forward ? b : a) == .orderedAscending
        }
        _origin = AnyHashable(sortDescriptor)
    }
}

extension SortDescriptor {
    /// The descriptor that orders `Compared` values as `descriptor` does, or nil when the
    /// descriptor names neither a key path into `Compared` nor a key.
    public init?(_ descriptor: NSSortDescriptor, comparing: Compared.Type) {
        if let origin = descriptor._origin as? SortDescriptor<Compared> {
            self = origin
            return
        }
        let keyPath = descriptor.keyPath as? PartialKeyPath<Compared>
        guard keyPath != nil || descriptor.key != nil else { return nil }
        let order = descriptor.ascending ? SortOrder.forward : .reverse
        func compared<Value: Comparable>(_: Value.Type) -> Self? {
            if let path = descriptor.keyPath as? KeyPath<Compared, Value> {
                return Self(unsafeBitCast(path, to: (any KeyPath<Compared, Value> & Sendable).self), order: order)
            }
            return (descriptor.keyPath as? KeyPath<Compared, Value?>).map {
                Self(unsafeBitCast($0, to: (any KeyPath<Compared, Value?> & Sendable).self), order: order)
            }
        }
        guard let path = keyPath else { return nil }
        let value = type(of: path).valueType
        guard let kind = ((value as? any _CDOptional.Type)?._cdWrappedType ?? value) as? any Comparable.Type,
              let made = compared(kind) else { return nil }
        self = made
    }
}

extension FetchedResults where Result: NSManagedObject {
    /// The request's sort descriptors as Foundation `SortDescriptor`s; setting them refetches.
    public var sortDescriptors: [SortDescriptor<Result>] {
        get { nsSortDescriptors.compactMap { SortDescriptor($0, comparing: Result.self) } }
        nonmutating set { nsSortDescriptors = newValue.map { NSSortDescriptor($0) } }
    }
}

extension SectionedFetchResults where Result: NSManagedObject {
    /// The request's sort descriptors as Foundation `SortDescriptor`s; setting them refetches.
    public var sortDescriptors: [SortDescriptor<Result>] {
        get { nsSortDescriptors.compactMap { SortDescriptor($0, comparing: Result.self) } }
        nonmutating set { nsSortDescriptors = newValue.map { NSSortDescriptor($0) } }
    }
}

extension FetchRequest.Configuration where Result: NSManagedObject {
    /// The configuration's sort descriptors as Foundation `SortDescriptor`s.
    public var sortDescriptors: [SortDescriptor<Result>] {
        get { nsSortDescriptors.compactMap { SortDescriptor($0, comparing: Result.self) } }
        set { nsSortDescriptors = newValue.map { NSSortDescriptor($0) } }
    }
}

extension SectionedFetchRequest.Configuration where Result: NSManagedObject {
    /// The configuration's sort descriptors as Foundation `SortDescriptor`s.
    public var sortDescriptors: [SortDescriptor<Result>] {
        get { nsSortDescriptors.compactMap { SortDescriptor($0, comparing: Result.self) } }
        set { nsSortDescriptors = newValue.map { NSSortDescriptor($0) } }
    }
}

extension FetchRequest where Result: NSManagedObject {
    /// A request for the objects of `Result`'s entity, sorted by Foundation sort descriptors.
    @_disfavoredOverload
    public init(sortDescriptors: [SortDescriptor<Result>], predicate: NSPredicate? = nil, animation: Animation? = nil) {
        self.init(sortDescriptors: sortDescriptors.map { NSSortDescriptor($0) }, predicate: predicate, animation: animation)
    }
}

extension SectionedFetchRequest where Result: NSManagedObject {
    /// A sectioned request for the objects of `Result`'s entity, sorted by Foundation sort
    /// descriptors.
    @_disfavoredOverload
    public init(sectionIdentifier: KeyPath<Result, SectionIdentifier>, sortDescriptors: [SortDescriptor<Result>], predicate: NSPredicate? = nil, animation: Animation? = nil) {
        self.init(sectionIdentifier: sectionIdentifier, sortDescriptors: sortDescriptors.map { NSSortDescriptor($0) }, predicate: predicate, animation: animation)
    }
}
