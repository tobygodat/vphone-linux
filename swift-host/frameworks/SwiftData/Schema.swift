import CoreData

public final class Schema: Hashable, @unchecked Sendable {
    public struct Version: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
        public let major: Int, minor: Int, patch: Int
        public init(_ major: Int, _ minor: Int, _ patch: Int) { (self.major, self.minor, self.patch) = (major, minor, patch) }
        public static func < (a: Self, b: Self) -> Bool { (a.major, a.minor, a.patch) < (b.major, b.minor, b.patch) }
        public var description: String { "\(major).\(minor).\(patch)" }
    }

    let types: [any PersistentModel.Type]
    public let version: Version
    public convenience init(_ types: any PersistentModel.Type..., version: Version = Version(1, 0, 0)) { self.init(types, version: version) }
    public init(_ types: [any PersistentModel.Type], version: Version = Version(1, 0, 0)) { (self.types, self.version) = (types, version) }
    public convenience init(versionedSchema: any VersionedSchema.Type) { self.init(versionedSchema.models, version: versionedSchema.versionIdentifier) }

    public var entities: [Entity] { Entities.related(to: types).map(Entity.init).sorted { $0.name < $1.name } }
    public var entitiesByName: [String: Entity] { Dictionary(uniqueKeysWithValues: entities.map { ($0.name, $0) }) }
    public static func entityName<T: PersistentModel>(for type: T.Type) -> String { "\(type)" }

    public static func == (a: Schema, b: Schema) -> Bool { a.version == b.version && Set(a.types.map { ObjectIdentifier($0) }) == Set(b.types.map { ObjectIdentifier($0) }) }
    public func hash(into hasher: inout Hasher) { hasher.combine(version); hasher.combine(Set(types.map { ObjectIdentifier($0) })) }

    public struct Entity {
        public let name: String, attributes: Set<Attribute>, relationships: Set<Relationship>
        init(_ type: any PersistentModel.Type) {
            name = "\(type)"
            attributes = Set(type._properties.filter { $0.destination == nil }.map { property in
                var attribute = property.attribute ?? Attribute()
                (attribute.name, attribute.isOptional) = (property.name, property.isOptional)
                return attribute
            })
            relationships = Set(type._properties.filter { $0.destination != nil }.map { property in
                var relationship = property.relationship ?? Relationship()
                (relationship.name, relationship.isOptional) = (property.name, property.isOptional)
                relationship.destination = property.destination.map { "\($0)" } ?? ""
                return relationship
            })
        }
    }

    public struct Attribute: Hashable, Sendable {
        public enum Option: Hashable, Sendable {
            case unique, externalStorage, ephemeral, spotlight, allowsCloudEncryption, preserveValueOnDeletion, transformable(by: String)
        }
        public internal(set) var name = "", isOptional = false
        public let options: [Option], originalName: String, hashModifier: String?
        public var isUnique: Bool { options.contains(.unique) }
        public init(_ options: Option..., originalName: String? = nil, hashModifier: String? = nil) {
            (self.options, self.originalName, self.hashModifier) = (options, originalName ?? "", hashModifier)
        }
    }

    public struct Relationship: Hashable, @unchecked Sendable {
        public enum Option: Hashable, Sendable { case unique }
        public enum DeleteRule: String, Codable, Sendable { case noAction, nullify, cascade, deny }
        public internal(set) var name = "", destination = "", isOptional = false
        public let deleteRule: DeleteRule, inverseKeyPath: AnyKeyPath?
        public let minimumModelCount: Int?, maximumModelCount: Int?
        public init(
            _ options: Option..., deleteRule: DeleteRule = .nullify, minimumModelCount: Int? = 0, maximumModelCount: Int? = 0,
            originalName: String? = nil, inverse: AnyKeyPath? = nil, hashModifier: String? = nil
        ) {
            (self.deleteRule, inverseKeyPath) = (deleteRule, inverse)
            (self.minimumModelCount, self.maximumModelCount) = (minimumModelCount, maximumModelCount)
        }
    }

    public struct Index<T: PersistentModel> {
        public enum Types<Value: PersistentModel> { case binary([PartialKeyPath<Value>]), rtree([PartialKeyPath<Value>]) }
    }
}

public protocol VersionedSchema: SendableMetatype {
    static var models: [any PersistentModel.Type] { get }
    static var versionIdentifier: Schema.Version { get }
}
public protocol SchemaMigrationPlan: SendableMetatype {
    static var schemas: [any VersionedSchema.Type] { get }
    static var stages: [MigrationStage] { get }
}
public enum MigrationStage: Sendable {
    case lightweight(fromVersion: any VersionedSchema.Type, toVersion: any VersionedSchema.Type)
    case custom(
        fromVersion: any VersionedSchema.Type, toVersion: any VersionedSchema.Type,
        willMigrate: (@Sendable (ModelContext) throws -> Void)?, didMigrate: (@Sendable (ModelContext) throws -> Void)?)
}
