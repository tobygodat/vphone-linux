import Foundation

/// A part of a view, which a `GeometryProxy` anywhere on the screen turns into its own coordinates.
public struct Anchor<Value>: Sendable {
    let spot: Located
    let source: Source

    /// Which part of the view, given where the view is.
    public struct Source: Sendable {
        /// Tells two sources apart.
        nonisolated(unsafe) let name: AnyHashable
        let find: @Sendable (CGRect) -> Value

        /// The wanted part of the view: in points from its corner, or as a share of its size.
        fileprivate init(_ part: CGRect, isShare: Bool, _ make: @escaping @Sendable (CGRect) -> Value) {
            name = [part.minX, part.minY, part.width, part.height, isShare ? 1 : 0] as [Double]
            find = { box in
                let (across, down) = isShare ? (box.width, box.height) : (1, 1)
                return make(CGRect(x: box.minX + part.minX * across, y: box.minY + part.minY * down,
                                   width: part.width * across, height: part.height * down))
            }
        }
        fileprivate init(_ name: AnyHashable, _ find: @escaping @Sendable (CGRect) -> Value) { (self.name, self.find) = (name, find) }

        public init<Item>(_ sources: [Anchor<Item>.Source]) where Value == [Item] {
            self.init(sources.map(\.name)) { box in sources.map { $0.find(box) } }
        }
        public init<Item>(_ source: Anchor<Item>.Source?) where Value == Item? {
            self.init(source?.name) { box in source?.find(box) }
        }
    }
}

extension Anchor: Equatable where Value: Equatable {
    public static func == (a: Self, b: Self) -> Bool { a.spot === b.spot && a.source.name == b.source.name }
}
extension Anchor: Hashable where Value: Hashable {
    public func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(spot))
        hasher.combine(source.name)
    }
}

extension Anchor.Source where Value == CGRect {
    public static var bounds: Self { Self(CGRect(x: 0, y: 0, width: 1, height: 1), isShare: true) { $0 } }
    public static func rect(_ rect: CGRect) -> Self { Self(rect, isShare: false) { $0 } }
}

extension Anchor.Source where Value == CGPoint {
    public static func point(_ point: CGPoint) -> Self { Self(CGRect(origin: point, size: .zero), isShare: false, \.origin) }
    public static func unitPoint(_ point: UnitPoint) -> Self {
        Self(CGRect(x: point.x, y: point.y, width: 0, height: 0), isShare: true, \.origin)
    }
    public static var topLeading: Self { unitPoint(.topLeading) }
    public static var top: Self { unitPoint(.top) }
    public static var topTrailing: Self { unitPoint(.topTrailing) }
    public static var leading: Self { unitPoint(.leading) }
    public static var center: Self { unitPoint(.center) }
    public static var trailing: Self { unitPoint(.trailing) }
    public static var bottomLeading: Self { unitPoint(.bottomLeading) }
    public static var bottom: Self { unitPoint(.bottom) }
    public static var bottomTrailing: Self { unitPoint(.bottomTrailing) }
}

extension GeometryProxy {
    public subscript<Value>(anchor: Anchor<Value>) -> Value {
        let (own, other) = (frame(in: .global), GeometryProxy(spot: anchor.spot).frame(in: .global))
        return anchor.source.find(other.offsetBy(dx: -own.minX, dy: -own.minY))
    }
}

extension View {
    public func anchorPreference<Value, Key: PreferenceKey>(
        key: Key.Type = Key.self, value: Anchor<Value>.Source, transform: @escaping (Anchor<Value>) -> Key.Value
    ) -> some View {
        anchored(value) { view, anchor in view.preference(key: key, value: transform(anchor)).group }
    }

    public func transformAnchorPreference<Value, Key: PreferenceKey>(
        key: Key.Type = Key.self, value: Anchor<Value>.Source, transform: @escaping (inout Key.Value, Anchor<Value>) -> Void
    ) -> some View {
        anchored(value) { view, anchor in view.transformPreference(key) { transform(&$0, anchor) }.group }
    }

    private func anchored<Value>(_ source: Anchor<Value>.Source, _ write: @escaping (Group, Anchor<Value>) -> Group) -> Group {
        let group = group
        return Group { tree in
            tree.watchesPlaces()
            return tree.keep({ $0 ?? Located() }) { (spot: Located) in
                tree.render(write(group, Anchor(spot: spot, source: source))).map { node in
                    var node = node
                    node.steps.append(.place(spot))
                    return node
                }
            }
        }
    }
}
