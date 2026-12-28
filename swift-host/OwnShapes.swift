import FoundationEssentials
import struct Foundation.CGPoint
import struct Foundation.CGRect
import struct Foundation.CGSize

extension Shape {
    nonisolated public var _look: _Look { _Look(PathLook(self)) }

    /// These change the path, not the view, so the result can still be filled and stroked.
    nonisolated public func transform(_ transform: CGAffineTransform) -> some Shape {
        edited(by: transform) { path, _ in path.applying(transform) }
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
        transform(CGAffineTransform(translationX: x, y: y))
    }
    @_disfavoredOverload nonisolated public func offset(_ offset: CGSize) -> some Shape {
        transform(CGAffineTransform(translationX: offset.width, y: offset.height))
    }
    @_disfavoredOverload nonisolated public func offset(_ offset: CGPoint) -> some Shape {
        transform(CGAffineTransform(translationX: offset.x, y: offset.y))
    }

    nonisolated private func turned(_ anchor: UnitPoint, _ change: CGAffineTransform) -> EditedShape {
        edited(by: change) { path, rect in
            let x = rect.minX + rect.width * CGFloat(anchor.x), y = rect.minY + rect.height * CGFloat(anchor.y)
            return path.applying(CGAffineTransform(translationX: -x, y: -y).concatenating(change)
                .concatenating(CGAffineTransform(translationX: x, y: y)))
        }
    }
    /// The line of a stroke gets wider with its shape. If only one side does, its width is between the two, where Apple's line varies.
    nonisolated private func edited(by transform: CGAffineTransform, _ change: @escaping PathLook.Edit) -> EditedShape {
        let look = _look
        var inside = look
        inside.stroke = nil
        var new = _Look((look.own as? PathLook ?? PathLook(EditedShape(_look: inside))).then(change))
        if var stroke = look.stroke {
            let growth = Double(abs(transform.a * transform.d - transform.b * transform.c)).squareRoot()
            stroke.lineWidth *= growth
            stroke.dash = stroke.dash.map { $0 * growth }
            stroke.dashPhase *= growth
            new.stroke = stroke
        }
        return EditedShape(_look: new)
    }
}

extension _Look {
    fileprivate init(_ own: PathLook) {
        self.init(Outline(kind: .path))
        self.own = own
    }
}

/// The app's shape itself, and what was done to its path since.
final class PathLook: OwnLook, @unchecked Sendable {
    typealias Edit = @Sendable (Path, CGRect) -> Path
    let shape: any Shape
    private let edits: [Edit]
    init(_ shape: any Shape, _ edits: [Edit] = []) { (self.shape, self.edits) = (shape, edits) }

    func then(_ edit: @escaping Edit) -> PathLook { PathLook(shape, edits + [edit]) }
    override func path(in rect: CGRect) -> Path { edits.reduce(shape.path(in: rect)) { $1($0, rect) } }
    override func trimmed(from start: Double, to end: Double) -> OwnLook {
        then { path, _ in path.trimmedPath(from: CGFloat(start), to: CGFloat(end)) }
    }

    /// Like SwiftUI, asks for the path once the size is known, and again when it changes.
    override func drawn(_ change: @escaping (inout Node) -> Void) -> Group {
        func open(_ shape: some Shape) -> Group { DrawnShape(shape: shape, edits: edits, change: change).group }
        return open(shape)
    }
}

/// A view of its own, so that the numbers of the shape move in an animation. Each moment has another path.
private struct DrawnShape<Content: Shape>: View, Animatable {
    var shape: Content
    let edits: [PathLook.Edit]
    let change: (inout Node) -> Void
    nonisolated var animatableData: Content.AnimatableData {
        get { shape.animatableData }
        set { shape.animatableData = newValue }
    }

    var body: Group {
        let look = PathLook(shape, edits)
        return Group { tree in
            tree.placed { place in
                var outline = look.path(in: CGRect(origin: .zero, size: place.size)).outline
                // While the size of the view moves, motion.py stretches the path from this one.
                outline.detail += ",\"made\":[\(Double(place.size.width)),\(Double(place.size.height))]"
                var node = Node(kind: "fill", ordered: true, extras: NodeExtrasBox(NodeExtras(shape: outline)))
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
