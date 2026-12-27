import FoundationEssentials
import struct Foundation.CGPoint
import struct Foundation.CGRect
import struct Foundation.CGSize

extension Shape {
    nonisolated public var _look: _Look { _Look { self.path(in: $0) } }

    /// These change the path, not the view, so the result can still be filled and stroked.
    nonisolated public func transform(_ transform: CGAffineTransform) -> some Shape {
        EditedShape(_look: _Look { self.path(in: $0).applying(transform) })
    }
    nonisolated public func scale(x: CGFloat = 1, y: CGFloat = 1, anchor: UnitPoint = .center) -> some Shape {
        turned(anchor, CGAffineTransform(scaleX: x, y: y))
    }
    nonisolated public func scale(_ scale: CGFloat, anchor: UnitPoint = .center) -> some Shape {
        turned(anchor, CGAffineTransform(scaleX: scale, y: scale))
    }
    nonisolated public func rotation(_ angle: Angle, anchor: UnitPoint = .center) -> some Shape {
        turned(anchor, CGAffineTransform(rotationAngle: CGFloat(angle.radians)))
    }
    @_disfavoredOverload nonisolated public func offset(x: CGFloat = 0, y: CGFloat = 0) -> some Shape {
        turned(.center, CGAffineTransform(translationX: x, y: y))
    }
    @_disfavoredOverload nonisolated public func offset(_ offset: CGSize) -> some Shape {
        turned(.center, CGAffineTransform(translationX: offset.width, y: offset.height))
    }
    @_disfavoredOverload nonisolated public func offset(_ offset: CGPoint) -> some Shape {
        turned(.center, CGAffineTransform(translationX: offset.x, y: offset.y))
    }

    nonisolated private func turned(_ anchor: UnitPoint, _ change: CGAffineTransform) -> EditedShape {
        EditedShape(_look: _Look { rect in
            let x = rect.minX + rect.width * CGFloat(anchor.x), y = rect.minY + rect.height * CGFloat(anchor.y)
            return self.path(in: rect).applying(CGAffineTransform(translationX: -x, y: -y).concatenating(change)
                .concatenating(CGAffineTransform(translationX: x, y: y)))
        })
    }
}

extension _Look {
    fileprivate init(_ path: @escaping @Sendable (CGRect) -> Path) {
        self.init(Outline(kind: .path))
        own = PathLook(path)
    }
}

private final class PathLook: OwnLook, @unchecked Sendable {
    let make: @Sendable (CGRect) -> Path
    init(_ make: @escaping @Sendable (CGRect) -> Path) { self.make = make }

    override func path(in rect: CGRect) -> Path { make(rect) }
    override func trimmed(from start: Double, to end: Double) -> OwnLook {
        PathLook { [make] in make($0).trimmedPath(from: CGFloat(start), to: CGFloat(end)) }
    }

    /// Like SwiftUI, asks for the path once the size is known, and again when it changes.
    override func drawn(_ change: @escaping (inout Node) -> Void) -> Group {
        Group { [make] tree in
            tree.placed { place in
                var node = Node(kind: "fill", shape: make(CGRect(origin: .zero, size: place.size)).outline, ordered: true)
                change(&node)
                return Group([node])
            } in: { inside in
                var node = Node(kind: "layers", children: inside, layerAlignment: .topLeading)
                node.order(.limits([0, 10, .infinity, 0, 10, .infinity], .topLeading))
                return node
            }
        }
    }
}
