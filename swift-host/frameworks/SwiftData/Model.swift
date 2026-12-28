@_exported import Foundation
import CoreData
import Observation

@attached(member, names: named(_$backing), named(_properties), named(_unique), named(init))
@attached(memberAttribute)
@attached(extension, conformances: PersistentModel)
public macro Model() = #externalMacro(module: "SwiftDataMacros", type: "ModelMacro")

@attached(accessor, names: named(init), named(get), named(set)) @attached(peer, names: prefixed(_))
public macro _PersistedProperty() = #externalMacro(module: "SwiftDataMacros", type: "PersistedPropertyMacro")

@attached(peer) public macro Attribute(
    _ options: Schema.Attribute.Option..., originalName: String? = nil, hashModifier: String? = nil
) = #externalMacro(module: "SwiftDataMacros", type: "MarkMacro")

@attached(peer) public macro Relationship(
    _ options: Schema.Relationship.Option..., deleteRule: Schema.Relationship.DeleteRule = .nullify, minimumModelCount: Int? = 0,
    maximumModelCount: Int? = 0, originalName: String? = nil, inverse: AnyKeyPath? = nil, hashModifier: String? = nil
) = #externalMacro(module: "SwiftDataMacros", type: "MarkMacro")

@attached(peer) public macro Transient() = #externalMacro(module: "SwiftDataMacros", type: "MarkMacro")

@freestanding(declaration) public macro Unique<T: PersistentModel>(
    _ constraints: [PartialKeyPath<T>]...
) = #externalMacro(module: "SwiftDataMacros", type: "NoteMacro")

@freestanding(declaration) public macro Index<T: PersistentModel>(
    _ indices: [PartialKeyPath<T>]...
) = #externalMacro(module: "SwiftDataMacros", type: "NoteMacro")

public struct _NoValue { public init() {} }

public protocol PersistentModel: AnyObject, Observable, Hashable, Identifiable {
    static var _properties: [_Property] { get }
    static var _unique: [[PartialKeyPath<Self>]] { get }
    var _$backing: _Backing { get }
    init(_backing: _Backing)
}

extension PersistentModel {
    public var id: PersistentIdentifier { persistentModelID }
    public var persistentModelID: PersistentIdentifier { PersistentIdentifier(id: _$backing.object(for: self).objectID) }
    public var modelContext: ModelContext? { _$backing.object(for: self).managedObjectContext.flatMap(ModelContext.of) }
    public var isDeleted: Bool { _$backing.object(for: self).isDeleted }
    public var hasChanges: Bool { _$backing.object(for: self).hasChanges }
    public static func == (a: Self, b: Self) -> Bool { a === b }
    public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}

public struct PersistentIdentifier: Hashable, Identifiable, @unchecked Sendable {
    let object: NSManagedObjectID
    init(id: NSManagedObjectID) { object = id }
    public var id: PersistentIdentifier { self }
    public var entityName: String { object.entity.name ?? "" }
}

/// The managed object behind a model. Core Data tells it of every change, also of those that it makes itself.
final class ModelObject: NSManagedObject {
    weak var held: (any PersistentModel)?
    /// Views may watch a model that nobody holds any more, so these outlive it.
    let registrar = ObservationRegistrar()
    var isRead = false

    var model: any PersistentModel {
        if let held { return held }
        let made = Entities.type(of: entity).init(_backing: _Backing(self))
        held = made
        return made
    }

    private var related: [ModelObject] {
        entity.relationshipsByName.keys.flatMap { name -> [ModelObject] in
            let value = value(forKey: name)
            return (value as? ModelObject).map { [$0] } ?? (value as? CoreData.NSOrderedSet)?.array.compactMap { $0 as? ModelObject } ?? []
        }
    }

    /// A model takes those it is related to into its context.
    func join(_ context: NSManagedObjectContext) {
        var rest = [self]
        while let object = rest.popLast() {
            let new = object.related.filter { $0.managedObjectContext == nil && !$0.isDeleted }
            for object in new { context.insert(object) }
            rest += new
        }
    }

    override func willChangeValue(forKey key: String) {
        super.willChangeValue(forKey: key)
        if isRead { Entities.properties(of: entity)[key]?.willChange(model, registrar) }
    }
    override func didChangeValue(forKey key: String) {
        super.didChangeValue(forKey: key)
        // A model keeps its constants, so one with other constants takes its place.
        if Entities.properties(of: entity)[key]?.isLet == true { held = nil }
        if isRead { Entities.properties(of: entity)[key]?.didChange(model, registrar) }
    }
}

/// Where a model's values are: at first only its initial values, then a managed object.
public final class _Backing {
    private var first: [(String, Any?)] = []
    private var made: ModelObject?

    public init() {}
    init(_ object: ModelObject) { made = object }

    public func start<V>(_ name: String, _ value: V) { first.append((name, value)) }

    func object(for model: any PersistentModel) -> ModelObject {
        if let made { return made }
        let type = Swift.type(of: model)
        let object = ModelObject(entity: Entities.entity(for: type), insertInto: nil)
        made = object
        for (name, value) in first { object.setValue(Value.stored(value), forKey: name) }
        for property in type._properties where property.isLet { object.setValue(Value.stored(property.read(model)), forKey: property.name) }
        first = []
        object.held = model
        return object
    }

    public func value<M: PersistentModel, V>(_ name: String, _ path: KeyPath<M, V>, of model: M) -> V {
        let object = object(for: model)
        object.isRead = true
        object.registrar.access(model, keyPath: path)
        return Value.read(object.value(forKey: name))
    }
    /// For a constant of a model that is made from the store.
    public func value<V>(_ name: String) -> V { Value.read(made?.value(forKey: name)) }
    public func set<V>(_ name: String, _ value: V, of model: any PersistentModel) {
        let object = object(for: model), new = Value.stored(value)
        object.setValue(new, forKey: name)
        guard object.entity.relationshipsByName[name] != nil else { return }
        let others = (new as? ModelObject).map { [$0] } ?? new as? [ModelObject] ?? []
        guard let context = object.managedObjectContext ?? others.lazy.compactMap(\.managedObjectContext).first else { return }
        if object.managedObjectContext == nil { context.insert(object) }
        object.join(context)
    }
}

protocol OptionalValue { static var wrapped: Any.Type { get }; static var empty: Self { get } }
extension Optional: OptionalValue { static var wrapped: Any.Type { Wrapped.self }; static var empty: Self { nil } }
protocol ArrayValue { static var element: Any.Type { get } }
extension Array: ArrayValue { static var element: Any.Type { Element.self } }

/// Between a property's Swift type and what Core Data keeps.
enum Value {
    static func kind(_ type: Any.Type) -> NSAttributeType {
        switch type {
        case is String.Type: .stringAttributeType
        case is Bool.Type: .booleanAttributeType
        case is any FixedWidthInteger.Type: .integer64AttributeType
        case is Double.Type, is Float.Type: .doubleAttributeType
        case is Decimal.Type: .decimalAttributeType
        case is Date.Type: .dateAttributeType
        case is UUID.Type: .UUIDAttributeType
        case is URL.Type: .URIAttributeType
        default: .binaryDataAttributeType
        }
    }

    static func stored(_ value: Any?) -> Any? {
        guard let value, let value = unwrapped(value) else { return nil }
        if let model = value as? any PersistentModel { return model._$backing.object(for: model) }
        if let models = value as? [any PersistentModel], (Swift.type(of: value) as? ArrayValue.Type)?.element is any PersistentModel.Type {
            return models.map { $0._$backing.object(for: $0) }
        }
        if value is Data || kind(Swift.type(of: value)) != .binaryDataAttributeType { return value }
        guard let value = value as? any Encodable else { fatalError("SwiftData can't store \(Swift.type(of: value)): it isn't Codable") }
        return try! JSONEncoder().encode([value].map(Coded.init))
    }

    private static func unwrapped(_ value: Any) -> Any? {
        guard Swift.type(of: value) is OptionalValue.Type else { return value }
        return Mirror(reflecting: value).children.first?.value
    }

    static func read<V>(_ raw: Any?) -> V {
        guard let raw else {
            if let empty = (V.self as? OptionalValue.Type)?.empty as? V { return empty }
            if V.self is ArrayValue.Type, let empty = [Any]() as? V { return empty }
            fatalError("SwiftData: a \(V.self) has no value")
        }
        let type = (V.self as? OptionalValue.Type)?.wrapped ?? V.self
        if let object = raw as? ModelObject { return object.model as! V }
        if let objects = raw as? CoreData.NSOrderedSet { return objects.array.map { ($0 as! ModelObject).model } as! V }
        if let integer = type as? any FixedWidthInteger.Type, let number = raw as? Int { return integer.init(truncatingIfNeeded: number) as! V }
        if type == Float.self, let number = raw as? Double { return Float(number) as! V }
        if let value = raw as? V { return value }
        guard let data = raw as? Data, let coded = type as? any Decodable.Type else { fatalError("SwiftData: \(raw) is not a \(V.self)") }
        return decode(coded, data) as! V
    }

    private static func decode<D: Decodable>(_ type: D.Type, _ data: Data) -> Any { try! JSONDecoder().decode([D].self, from: data)[0] }
}

private struct Coded: Encodable {
    let value: any Encodable
    func encode(to encoder: any Encoder) throws { try value.encode(to: encoder) }
}

public struct _Property: @unchecked Sendable {
    let name: String, keyPath: AnyKeyPath, isLet: Bool
    let attribute: Schema.Attribute?, relationship: Schema.Relationship?
    let type: Any.Type
    let read: (AnyObject) -> Any
    let willChange: (AnyObject, ObservationRegistrar) -> Void
    let didChange: (AnyObject, ObservationRegistrar) -> Void

    public init<M: PersistentModel, V>(
        _ name: String, _ path: KeyPath<M, V>, isLet: Bool, attribute: Schema.Attribute? = nil, relationship: Schema.Relationship? = nil
    ) {
        (self.name, keyPath, self.isLet) = (name, path, isLet)
        (self.attribute, self.relationship, type) = (attribute, relationship, V.self)
        read = { ($0 as! M)[keyPath: path] }
        willChange = { $1.willSet($0 as! M, keyPath: path) }
        didChange = { $1.didSet($0 as! M, keyPath: path) }
    }

    var isOptional: Bool { type is OptionalValue.Type }
    private var plain: Any.Type { (type as? OptionalValue.Type)?.wrapped ?? type }
    var isToMany: Bool { (plain as? ArrayValue.Type)?.element is any PersistentModel.Type }
    var destination: (any PersistentModel.Type)? { plain as? any PersistentModel.Type ?? (plain as? ArrayValue.Type)?.element as? any PersistentModel.Type }
    var kind: NSAttributeType { Value.kind(plain) }
}

/// The entity of each model class, made when it is first needed together with those it is related to.
enum Entities {
    private static let lock = NSRecursiveLock()
    nonisolated(unsafe) private static var made: [ObjectIdentifier: NSEntityDescription] = [:]
    nonisolated(unsafe) private static var types: [ObjectIdentifier: any PersistentModel.Type] = [:]
    nonisolated(unsafe) private static var tables: [ObjectIdentifier: [String: _Property]] = [:]

    static func type(of entity: NSEntityDescription) -> any PersistentModel.Type { lock.withLock { types[ObjectIdentifier(entity)]! } }
    static func properties(of entity: NSEntityDescription) -> [String: _Property] { lock.withLock { tables[ObjectIdentifier(entity)]! } }

    static func entity(for type: any PersistentModel.Type) -> NSEntityDescription {
        lock.withLock {
            if let entity = made[ObjectIdentifier(type)] { return entity }
            build(related(to: [type]))
            return made[ObjectIdentifier(type)]!
        }
    }

    static func related(to types: [any PersistentModel.Type]) -> [any PersistentModel.Type] {
        var found: [any PersistentModel.Type] = [], rest = types
        while let type = rest.popLast() {
            if found.contains(where: { $0 == type }) { continue }
            found.append(type)
            rest += type._properties.compactMap(\.destination)
        }
        return found
    }

    private static func build(_ all: [any PersistentModel.Type]) {
        let new = all.filter { made[ObjectIdentifier($0)] == nil }
        for type in new {
            let entity = NSEntityDescription._generated(
                "\(type)", className: "\(type)", class: ModelObject.self, module: "", properties: type._properties.map { describe($0, of: type, among: all) },
                unique: type._properties.filter { $0.attribute?.options.contains(.unique) == true }.map { [$0.name] } + unique(type))
            made[ObjectIdentifier(type)] = entity
            types[ObjectIdentifier(entity)] = type
            tables[ObjectIdentifier(entity)] = Dictionary(uniqueKeysWithValues: type._properties.map { ($0.name, $0) })
        }
        for type in new {
            let entity = made[ObjectIdentifier(type)]!
            for property in type._properties {
                guard let destination = property.destination else { continue }
                let relationship = entity.relationshipsByName[property.name], target = made[ObjectIdentifier(destination)]!
                relationship?.destinationEntity = target
                relationship?.inverseRelationship = inverse(of: property, in: type, at: destination).flatMap { target.relationshipsByName[$0] }
            }
        }
    }

    private static func unique<M: PersistentModel>(_ type: M.Type) -> [[String]] {
        type._unique.map { paths in paths.compactMap { path in type._properties.first { $0.keyPath == path }?.name } }
    }

    private static func describe(_ property: _Property, of type: any PersistentModel.Type, among all: [any PersistentModel.Type]) -> NSPropertyDescription {
        guard let destination = property.destination else {
            return NSAttributeDescription._generated(property.name, property.kind, optional: property.isOptional)
        }
        let rule: NSDeleteRule = switch property.relationship?.deleteRule {
        case .cascade: .cascadeDeleteRule
        case .deny: .denyDeleteRule
        case .noAction: .noActionDeleteRule
        default: .nullifyDeleteRule
        }
        return NSRelationshipDescription._generated(
            property.name, destination: "\(destination)", inverse: nil, toMany: property.isToMany, ordered: property.isToMany,
            optional: property.isOptional || property.isToMany, deleteRule: rule)
    }

    /// The other side names this one, or is the only pair between the two that nobody names.
    private static func inverse(of property: _Property, in type: any PersistentModel.Type, at destination: any PersistentModel.Type) -> String? {
        if let path = property.relationship?.inverse { return destination._properties.first { $0.keyPath == path }?.name }
        let back = destination._properties.filter { $0.destination == type }
        if let named = back.first(where: { $0.relationship?.inverse == property.keyPath }) { return named.name }
        let open = back.filter { $0.relationship?.inverse == nil }
        let mine = type._properties.filter { $0.destination == destination && $0.relationship?.inverse == nil }
        return open.count == 1 && mine.count == 1 && (type != destination) ? open[0].name : nil
    }
}

public final class Schema: @unchecked Sendable {
    let types: [any PersistentModel.Type]
    public init(_ types: [any PersistentModel.Type]) { self.types = types }

    public struct Attribute: Sendable {
        public enum Option: Sendable { case unique, externalStorage, ephemeral, spotlight, allowsCloudEncryption, preserveValueOnDeletion }
        public let options: [Option]
        public init(_ options: Option..., originalName: String? = nil, hashModifier: String? = nil) { self.options = options }
    }

    public struct Relationship: @unchecked Sendable {
        public enum Option: Sendable { case unique }
        public enum DeleteRule: String, Sendable { case noAction, nullify, cascade, deny }
        public let deleteRule: DeleteRule, inverse: AnyKeyPath?
        public init(
            _ options: Option..., deleteRule: DeleteRule = .nullify, minimumModelCount: Int? = 0, maximumModelCount: Int? = 0,
            originalName: String? = nil, inverse: AnyKeyPath? = nil, hashModifier: String? = nil
        ) { (self.deleteRule, self.inverse) = (deleteRule, inverse) }
    }
}
