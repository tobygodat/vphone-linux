import struct Foundation.CGFloat
import struct Foundation.CGSize

/// A 3 by 3 matrix for points written as rows: the third column says how far away a point is.
public struct ProjectionTransform: Equatable, Sendable {
    public var m11: CGFloat = 1, m12: CGFloat = 0, m13: CGFloat = 0
    public var m21: CGFloat = 0, m22: CGFloat = 1, m23: CGFloat = 0
    public var m31: CGFloat = 0, m32: CGFloat = 0, m33: CGFloat = 1

    public init() {}
    public init(_ m: CGAffineTransform) { (m11, m12, m21, m22, m31, m32) = (m.a, m.b, m.c, m.d, m.tx, m.ty) }

    public var isIdentity: Bool { self == ProjectionTransform() }
    public var isAffine: Bool { m13 == 0 && m23 == 0 && m33 == 1 }

    /// False, and no change, if the transform cannot be undone.
    public mutating func invert() -> Bool {
        let (a, b, c) = (m22 * m33 - m23 * m32, m23 * m31 - m21 * m33, m21 * m32 - m22 * m31)
        let size = m11 * a + m12 * b + m13 * c
        guard size != 0 else { return false }
        let old = self
        (m11, m12, m13) = (a / size, (old.m13 * old.m32 - old.m12 * old.m33) / size, (old.m12 * old.m23 - old.m13 * old.m22) / size)
        (m21, m22, m23) = (b / size, (old.m11 * old.m33 - old.m13 * old.m31) / size, (old.m13 * old.m21 - old.m11 * old.m23) / size)
        (m31, m32, m33) = (c / size, (old.m12 * old.m31 - old.m11 * old.m32) / size, (old.m11 * old.m22 - old.m12 * old.m21) / size)
        return true
    }
    public func inverted() -> Self {
        var result = self
        _ = result.invert()
        return result
    }
    /// This one first, then the other.
    public func concatenating(_ next: Self) -> Self {
        func row(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> (CGFloat, CGFloat, CGFloat) {
            (x * next.m11 + y * next.m21 + z * next.m31, x * next.m12 + y * next.m22 + z * next.m32, x * next.m13 + y * next.m23 + z * next.m33)
        }
        var result = Self()
        (result.m11, result.m12, result.m13) = row(m11, m12, m13)
        (result.m21, result.m22, result.m23) = row(m21, m22, m23)
        (result.m31, result.m32, result.m33) = row(m31, m32, m33)
        return result
    }

    fileprivate var numbers: [Double] { [m11, m21, m31, m12, m22, m32, m13, m23, m33].map { Double($0) } }
    /// How far it moves everything, if it does nothing else.
    fileprivate var shift: [Double]? {
        var rest = self
        (rest.m31, rest.m32) = (0, 0)
        return rest.isIdentity ? [Double(m31), Double(m32)] : nil
    }
}

/// Changes where a view is drawn, but not the room it takes. Its numbers move as those of any other animatable modifier.
/// Conforming types are not isolated to the main actor, as on Apple, so that their numbers can be read from anywhere.
public nonisolated protocol GeometryEffect: Animatable, ViewModifier {
    func effectValue(size: CGSize) -> ProjectionTransform
}

extension GeometryEffect {
    @MainActor public func body(content: Content) -> some View { drawn(content.body, movesFrames: true) }
    /// Geometry readers inside go on giving the place without the effect.
    public func ignoredByLayout() -> some GeometryEffect { IgnoredByLayout(effect: self) }

    @MainActor fileprivate func drawn(_ content: Group, movesFrames: Bool) -> Group {
        Group { tree in
            tree.located { spot in
                spot.read()
                // The size is known once the view was placed. That builds it again.
                guard spot.isPlaced else { return tree.render(content) }
                let transform = effectValue(size: CGSize(width: spot.box.width, height: spot.box.height))
                if movesFrames, let shift = transform.shift { return tree.render(content.effect("offset", shift)) }
                return tree.render(content.effect("map", transform.numbers))
            }
        }
    }
}

private struct IgnoredByLayout<Effect: GeometryEffect>: GeometryEffect {
    var effect: Effect
    var animatableData: Effect.AnimatableData {
        get { effect.animatableData }
        set { effect.animatableData = newValue }
    }
    func effectValue(size: CGSize) -> ProjectionTransform { effect.effectValue(size: size) }
    @MainActor func body(content: Content) -> some View { effect.drawn(content.body, movesFrames: false) }
}

extension View {
    public func projectionEffect(_ transform: ProjectionTransform) -> some View { effect("map", transform.numbers) }
    public func transformEffect(_ transform: CGAffineTransform) -> some View { projectionEffect(ProjectionTransform(transform)) }
}
