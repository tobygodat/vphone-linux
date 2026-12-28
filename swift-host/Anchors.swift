import struct Foundation.CGFloat
import struct Foundation.CGPoint
import struct Foundation.CGRect
import struct Foundation.CGSize

/// A place in a view that another view can ask for in its own coordinates, with the proxy of a `GeometryReader`.
public struct Anchor<Value>: Sendable {
    let spot: Located
    let source: Source

    public struct Source: Sendable {
        /// The value in the coordinates that the view's box is given in.
        let find: @Sendable (Box) -> Value
    }
}

/// Two anchors are equal if they name the same place in the same view, even after that view moved.
extension Anchor: Equatable where Value: Equatable {
    public static func == (a: Self, b: Self) -> Bool {
        let box = Box(x: 0, y: 0, width: 1, height: 1), wide = Box(x: 0, y: 0, width: 3, height: 2)
        return a.spot === b.spot && a.source.find(box) == b.source.find(box) && a.source.find(wide) == b.source.find(wide)
    }
}
extension Anchor: Hashable where Value: Hashable {
    public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(spot)) }
}

extension Anchor.Source where Value == CGRect {
    public static var bounds: Self { Self { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) } }
    public static func rect(_ rect: CGRect) -> Self {
        Self { CGRect(x: $0.x + Double(rect.minX), y: $0.y + Double(rect.minY), width: Double(rect.width), height: Double(rect.height)) }
    }
}
extension Anchor.Source where Value == CGPoint {
    public static func point(_ point: CGPoint) -> Self { Self { CGPoint(x: $0.x + Double(point.x), y: $0.y + Double(point.y)) } }
    public static func unitPoint(_ point: UnitPoint) -> Self {
        Self { CGPoint(x: $0.x + $0.width * point.x, y: $0.y + $0.height * point.y) }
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
extension Anchor.Source {
    public init<T>(_ array: [Anchor<T>.Source]) where Value == [T] { self.init { box in array.map { $0.find(box) } } }
    public init<T>(_ anchor: Anchor<T>.Source?) where Value == T? { self.init { box in anchor.map { $0.find(box) } } }
}

extension View {
    /// Replaces what the views inside wrote, as `preference` does.
    public func anchorPreference<Value, Key: PreferenceKey>(
        key _: Key.Type = Key.self, value: Anchor<Value>.Source, transform: @escaping (Anchor<Value>) -> Key.Value
    ) -> some View {
        anchored(Key.self, value) { _, anchor in transform(anchor) }
    }

    public func transformAnchorPreference<Value, Key: PreferenceKey>(
        key _: Key.Type = Key.self, value: Anchor<Value>.Source, transform: @escaping (inout Key.Value, Anchor<Value>) -> Void
    ) -> some View {
        anchored(Key.self, value) { written, anchor in
            var value = written ?? Key.defaultValue
            transform(&value, anchor)
            return value
        }
    }

    private func anchored<Value, Key: PreferenceKey>(
        _ key: Key.Type, _ source: Anchor<Value>.Source, _ change: @escaping (Key.Value?, Anchor<Value>) -> Key.Value
    ) -> Group {
        let group = group
        return Group { tree in
            tree.located { spot in
                tree.collect(key, from: group) { written in
                    Reading.track { change(written, Anchor(spot: spot, source: source)) }
                }
            }
        }
    }
}
