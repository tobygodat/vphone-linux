/// Names views that share their place, see `matchedGeometryEffect`. Each view that declares one has its own.
@preconcurrency @MainActor @propertyWrapper public struct Namespace: StateProperty, Comparing {
    public struct ID: Hashable, Sendable { let number: Int }
    fileprivate final class Number {
        let value: Int
        init(_ value: Int) { self.value = value }
    }
    fileprivate final class Place { var number: Number? }
    private static var last = 0
    private let place = Place()

    public nonisolated init() {}
    public var wrappedValue: ID { ID(number: place.number?.value ?? 0) }

    func isSame(as other: Namespace) -> Bool { true }
    func fresh() -> Namespace { Namespace() }

    func attach(to previous: AnyObject?, in tree: ViewTree) -> AnyObject {
        if previous == nil { Self.last += 1 }
        let own = previous as? Number ?? Number(Self.last)
        place.number = own
        return own
    }
}

public struct MatchedGeometryProperties: OptionSet, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let position = Self(rawValue: 1), size = Self(rawValue: 2)
    public static let frame: Self = [.position, .size]
}

extension View {
    public func matchedGeometryEffect<ID: Hashable>(
        id: ID, in namespace: Namespace.ID, properties: MatchedGeometryProperties = .frame, anchor: UnitPoint = .center, isSource: Bool = true
    ) -> some View {
        let name = (try? quoted("\(namespace.number) \(id)")) ?? "\"\""
        return modify { $0.order(.effect("[\"match\",\(name),\(properties.contains(.position)),\(properties.contains(.size)),\(anchor.x),\(anchor.y),\(isSource)]")) }
    }
}
