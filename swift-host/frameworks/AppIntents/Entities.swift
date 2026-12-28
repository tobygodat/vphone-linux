import CoreSpotlight
import Foundation
@_spi(Resources) import SwiftUI
import VPhoneStrings

public protocol AppValue: PersistentlyIdentifiable, TypeDisplayRepresentable, _IntentValue, Sendable {}
public protocol AppEnum: AppValue, StaticDisplayRepresentable, RawRepresentable where RawValue: LosslessStringConvertible {}

public protocol AppEntity: AppValue, DisplayRepresentable, Identifiable where Self == ValueType, ID: EntityIdentifierConvertible & Sendable {
    associatedtype DefaultQuery: EntityQuery where DefaultQuery.Entity == ValueType
    static var defaultQuery: DefaultQuery { get }
}
extension AppEntity { public typealias Property = EntityProperty }
public protocol IndexedEntity: AppEntity {
    var attributeSet: CSSearchableItemAttributeSet { get }
    var hideInSpotlight: Bool { get }
}
extension IndexedEntity {
    public var defaultAttributeSet: CSSearchableItemAttributeSet {
        let shown = displayRepresentation, attributes = CSSearchableItemAttributeSet(contentType: .content)
        attributes.displayName = String(localized: shown.title)
        attributes.contentDescription = shown.subtitle.map { String(localized: $0) }
        return attributes
    }
    public var attributeSet: CSSearchableItemAttributeSet { defaultAttributeSet }
    public var hideInSpotlight: Bool { false }
}
public protocol TransientAppEntity: AppEntity { init() }
extension TransientAppEntity {
    public var id: UUID { UUID() }
    public static var defaultQuery: _TransientAppEntityQuery<Self> { _TransientAppEntityQuery() }
}
public struct _TransientAppEntityQuery<Entity: TransientAppEntity>: EntityQuery {
    public init() {}
    public func entities(for identifiers: [Entity.ID]) async throws -> [Entity] { [] }
}

public protocol EntityIdentifierConvertible {
    var entityIdentifierString: String { get }
    static func entityIdentifier(for entityIdentifierString: String) -> Self?
}
extension EntityIdentifierConvertible where Self: LosslessStringConvertible {
    public var entityIdentifierString: String { description }
    public static func entityIdentifier(for entityIdentifierString: String) -> Self? { Self(entityIdentifierString) }
}
extension String: EntityIdentifierConvertible {}
extension Int: EntityIdentifierConvertible {}
extension Float: EntityIdentifierConvertible {}
extension UUID: EntityIdentifierConvertible {
    public var entityIdentifierString: String { uuidString }
    public static func entityIdentifier(for entityIdentifierString: String) -> UUID? { UUID(uuidString: entityIdentifierString) }
}
public struct EntityIdentifier: Hashable, Sendable, CustomStringConvertible {
    public let entityType: any AppEntity.Type
    public let identifier: String
    public init<Entity: AppEntity>(for entity: Entity) { self.init(for: Entity.self, identifier: entity.id) }
    public init<Entity: AppEntity>(for entityType: Entity.Type, identifier: Entity.ID) {
        (self.entityType, self.identifier) = (entityType, identifier.entityIdentifierString)
    }
    public var description: String { "\(entityType)/\(identifier)" }
    public static func == (a: Self, b: Self) -> Bool { a.identifier == b.identifier && a.entityType == b.entityType }
    public func hash(into hasher: inout Hasher) { hasher.combine(identifier) }
}

public protocol ResultsCollection<Result> {
    associatedtype Result: _IntentValue
    var items: [Result.ValueType] { get }
}
extension Array: ResultsCollection where Element: _IntentValue {
    public typealias Result = Element
    public var items: [Element.ValueType] { compactMap { $0 as? Element.ValueType } }
}
public struct IntentItem<Value: _IntentValue> {
    public var value: Value
    public var description: DisplayRepresentation
    public init(_ value: Value, title: LocalizedStringResource, subtitle: LocalizedStringResource? = nil, image: DisplayRepresentation.Image? = nil) {
        (self.value, description) = (value, DisplayRepresentation(title: title, subtitle: subtitle, image: image))
    }
    public init(_ value: Value) {
        self.value = value
        description = (value as? any InstanceDisplayRepresentable)?.displayRepresentation ?? "\(String(describing: value))"
    }
    @resultBuilder public enum Builder {
        public static func buildExpression(_ item: Value) -> IntentItem { IntentItem(item) }
        public static func buildExpression(_ item: IntentItem) -> IntentItem { item }
        public static func buildBlock(_ items: IntentItem...) -> [IntentItem] { items }
        public static func buildBlock(_ items: [IntentItem]) -> [IntentItem] { items }
        public static func buildArray(_ parts: [[IntentItem]]) -> [IntentItem] { parts.flatMap { $0 } }
    }
}
extension IntentItem: Sendable where Value: Sendable {}
public struct IntentItemSection<Result: _IntentValue> {
    public var description: DisplayRepresentation?
    public var items: [IntentItem<Result>]
    public init(items: [IntentItem<Result>]) { (description, self.items) = (nil, items) }
    public init(_ title: LocalizedStringResource, items: [IntentItem<Result>]) { (description, self.items) = (DisplayRepresentation(title: title), items) }
    public init(_ title: LocalizedStringResource, items: [Result]) { self.init(title, items: items.map { IntentItem($0) }) }
    public init(_ title: LocalizedStringResource? = nil, @IntentItem<Result>.Builder itemsBuilder: () -> [IntentItem<Result>]) {
        (description, items) = (title.map { DisplayRepresentation(title: $0) }, itemsBuilder())
    }
    @resultBuilder public enum Builder {
        public static func buildBlock(_ sections: IntentItemSection...) -> [IntentItemSection] { sections }
        public static func buildBlock(_ items: IntentItem<Result>...) -> [IntentItemSection] { [IntentItemSection(items: items)] }
    }
}
extension IntentItemSection: Sendable where Result: Sendable {}
public struct IntentItemCollection<Result: _IntentValue>: ResultsCollection {
    public var sections: [IntentItemSection<Result>]
    public var promptLabel: LocalizedStringResource?
    public var usesIndexedCollation: Bool
    public init(promptLabel: LocalizedStringResource? = nil, usesIndexedCollation: Bool = false, sections: [IntentItemSection<Result>]) {
        (self.promptLabel, self.usesIndexedCollation, self.sections) = (promptLabel, usesIndexedCollation, sections)
    }
    public init(promptLabel: LocalizedStringResource? = nil, usesIndexedCollation: Bool = false, items: [Result]) where Result: DisplayRepresentable {
        self.init(promptLabel: promptLabel, usesIndexedCollation: usesIndexedCollation, sections: [IntentItemSection(items: items.map { IntentItem($0) })])
    }
    public init(promptLabel: LocalizedStringResource? = nil, usesIndexedCollation: Bool = false,
                @IntentItemSection<Result>.Builder sectionsBuilder: () -> [IntentItemSection<Result>]) {
        self.init(promptLabel: promptLabel, usesIndexedCollation: usesIndexedCollation, sections: sectionsBuilder())
    }
    public var items: [Result.ValueType] { sections.flatMap(\.items).compactMap { $0.value as? Result.ValueType } }
    public static var empty: Self { Self(sections: []) }
}
extension IntentItemCollection: Sendable where Result: Sendable {}

public protocol DynamicOptionsProvider: _SupportsAppDependencies {
    associatedtype Result: ResultsCollection
    associatedtype DefaultValue: _IntentValue = Result.Result where DefaultValue.ValueType == Result.Result.ValueType
    func results() async throws -> Result
    func defaultResult() async -> DefaultValue?
}
extension DynamicOptionsProvider {
    public typealias ItemCollection = IntentItemCollection
    public typealias ItemSection<R> = IntentItemSection<R> where R == Result.Result
    public typealias Item<R> = IntentItem<R> where R == Result.Result
    public func defaultResult() async -> DefaultValue? { nil }
}
public protocol EntityQuery: DynamicOptionsProvider, PersistentlyIdentifiable, Sendable {
    associatedtype Entity: AppEntity = Result.Result.ValueType where Entity == Result.Result
    associatedtype Result = [Entity]
    init()
    func entities(for identifiers: [Entity.ID]) async throws -> [Entity]
    func suggestedEntities() async throws -> Result
}
extension EntityQuery {
    public func suggestedEntities() async throws -> Result {
        if let none = [Entity]() as? Result ?? IntentItemCollection<Entity>.empty as? Result { return none }
        throw AppIntentError(description: "\(Self.self) suggests no entities.")
    }
    public func results() async throws -> Result { try await suggestedEntities() }
}
public protocol EntityStringQuery: EntityQuery { func entities(matching string: String) async throws -> Result }
public protocol EnumerableEntityQuery: EntityQuery { func allEntities() async throws -> Result }
extension EnumerableEntityQuery { public func suggestedEntities() async throws -> Result { try await allEntities() } }

extension CSSearchableItem {
    public convenience init<Entity: IndexedEntity>(appEntity: Entity, priority: Int = 0) {
        self.init(uniqueIdentifier: EntityIdentifier(for: appEntity).description, domainIdentifier: "\(Entity.self)", attributeSet: appEntity.attributeSet)
    }
    public func associateAppEntity(_ appEntity: some IndexedEntity, priority: Int = 0) {}
}
extension CSSearchableIndex {
    public func indexAppEntities<Entity: IndexedEntity>(_ appEntities: [Entity], priority: Int = 0) async throws {
        try await indexSearchableItems(appEntities.map { CSSearchableItem(appEntity: $0, priority: priority) })
    }
    public func deleteAppEntities<Entity: IndexedEntity>(identifiedBy identifiers: [Entity.ID], ofType type: Entity.Type) async throws {
        try await deleteSearchableItems(withIdentifiers: identifiers.map { EntityIdentifier(for: type, identifier: $0).description })
    }
    public func deleteAppEntities<Entity: IndexedEntity>(ofType type: Entity.Type) async throws {
        try await deleteSearchableItems(withDomainIdentifiers: ["\(type)"])
    }
}

extension NSUserActivity {
    private static let key = "_vphoneAppEntity"
    public var appEntityIdentifier: EntityIdentifier? {
        get { userInfo?[Self.key] as? EntityIdentifier }
        set { if newValue != nil || userInfo != nil { addUserInfoEntries(from: [Self.key: newValue as Any]) } }
    }
}
extension View {
    /// Tells Siri what a view shows. There is nobody to tell here.
    public func appEntityIdentifier(_ identifier: EntityIdentifier?) -> some View { self }
    public func appEntityIdentifier<I: Hashable>(forSelectionType itemType: I.Type = I.self, identifier: @escaping @Sendable (I) -> EntityIdentifier?) -> some View { self }
}
