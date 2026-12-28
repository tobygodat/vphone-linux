import FoundationEssentials

/// Values of any types, one for each screen above the root of a `NavigationStack`.
public struct NavigationPath: Equatable {
    struct Item: Equatable {
        let value: AnyHashable
        /// The type and the JSON of a value that can be saved.
        var coded: (() -> (type: String, json: String)?)?
        static func == (a: Item, b: Item) -> Bool { a.value == b.value }
    }
    var items: [Item] = []

    public init() {}
    public init<S: Sequence>(_ elements: S) where S.Element: Hashable { items = elements.map { Item(value: AnyHashable($0)) } }
    public init<S: Sequence>(_ elements: S) where S.Element: Hashable & Codable { for element in elements { append(element) } }
    public init(_ codable: CodableRepresentation) { items = codable.items }

    public var count: Int { items.count }
    public var isEmpty: Bool { items.isEmpty }
    public mutating func append<V: Hashable>(_ value: V) { items.append(Item(value: AnyHashable(value))) }
    public mutating func append<V: Hashable & Codable>(_ value: V) {
        items.append(Item(value: AnyHashable(value)) {
            guard let type = _mangledTypeName(V.self), let data = try? JSONEncoder().encode(value) else { return nil }
            return (type, String(decoding: data, as: UTF8.self))
        })
    }
    public mutating func removeLast(_ k: Int = 1) { items.removeLast(k) }

    /// nil if one of the values can't be saved.
    public var codable: CodableRepresentation? {
        items.allSatisfy { $0.coded != nil || $0.value.base is any Codable } ? CodableRepresentation(items: items) : nil
    }

    /// A list with the name of the type and the JSON of each value, the last one first.
    public struct CodableRepresentation: Codable, Equatable {
        fileprivate let items: [Item]
        fileprivate init(items: [Item]) { self.items = items }

        public init(from decoder: any Decoder) throws {
            var list = try decoder.unkeyedContainer()
            var path = NavigationPath()
            while !list.isAtEnd {
                let name = try list.decode(String.self), json = try list.decode(String.self)
                guard let type = _typeByName(name) as? any (Hashable & Codable).Type else {
                    throw DecodingError.dataCorruptedError(in: list, debugDescription: "\(name) is no type that can be decoded.")
                }
                func add<V: Hashable & Codable>(_ type: V.Type) throws { path.append(try JSONDecoder().decode(type, from: Data(json.utf8))) }
                try add(type)
            }
            items = path.items.reversed()
        }

        public func encode(to encoder: any Encoder) throws {
            var list = encoder.unkeyedContainer()
            for item in items.reversed() {
                var path = NavigationPath()
                if item.coded == nil, let value = item.value.base as? any (Hashable & Codable) { path.append(value) }
                guard let (type, json) = (item.coded ?? path.items.first?.coded)?() else {
                    throw EncodingError.invalidValue(item.value.base, .init(codingPath: list.codingPath, debugDescription: "Can't be saved."))
                }
                try list.encode(type)
                try list.encode(json)
            }
        }
    }
}
