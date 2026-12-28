/// What a scroll view keeps to an anchor: its first place, its place when its length changes, and content that is shorter than it.
public struct ScrollAnchorRole: Hashable, Sendable {
    private let id: Int
    public static let initialOffset = Self(id: 0), sizeChanges = Self(id: 1), alignment = Self(id: 2)
}

private final class Anchoring: ScrollPull {
    var all: UnitPoint?
    /// The value is nil for a role that behaves as without an anchor.
    var roles: [ScrollAnchorRole: UnitPoint?] = [:]
    /// Until somebody scrolls, it goes back to the anchor of its first place whenever its length changes, as recorded.
    private var isMoved = false
    /// Whether somebody left it at its anchor for changes of its length. It stays there until somebody scrolls away.
    private var isHeld = false

    private func anchor(_ role: ScrollAnchorRole) -> UnitPoint? { roles[role] ?? all }

    override func place(_ spot: ScrollSpot, spare: (Double, Double), axes: Axis.Set, byHand: Bool, aligns: Bool) {
        isMoved = isMoved || byHand
        let start = isMoved ? nil : anchor(.initialOffset), kept = anchor(.sizeChanges)
        let rest = aligns ? anchor(.alignment) ?? .topLeading : .topLeading
        func at(_ point: UnitPoint, _ way: Axis.Set, _ spare: Double) -> Double {
            !axes.contains(way) ? 0 : spare < 0 ? spare * (way == .vertical ? rest.y : rest.x) : spare * (way == .vertical ? point.y : point.x)
        }
        func place(_ point: UnitPoint) -> (Double, Double) { (at(point, .horizontal, spare.0), at(point, .vertical, spare.1)) }
        if let point = start ?? (isHeld && !byHand ? kept : nil) {
            (spot.x, spot.y) = place(point)
        } else {
            let (low, high) = (place(UnitPoint(x: 0, y: 0)), place(UnitPoint(x: 1, y: 1)))
            (spot.x, spot.y) = (max(low.0, min(spot.x, high.0)), max(low.1, min(spot.y, high.1)))
        }
        guard byHand || start != nil, let kept else { return }
        let end = place(kept)
        isHeld = abs(spot.x - end.0) < 0.5 && abs(spot.y - end.1) < 0.5
    }
}

private extension Node {
    /// Finds this list or scroll view, or those inside this view.
    @MainActor func anchorScrolls(_ change: (Anchoring) -> Void) {
        guard let spot else {
            children?.forEach { $0.anchorScrolls(change) }
            return
        }
        let pull = spot.pull as? Anchoring ?? Anchoring()
        change(pull)
        spot.pull = pull
    }
}

extension View {
    /// Where a scroll view starts, and where it goes back to while its content grows until somebody scrolls away.
    public func defaultScrollAnchor(_ anchor: UnitPoint?) -> some View { anchorsScrolls { $0.all = anchor } }
    /// For one of the roles. It counts more than the anchor for all of them.
    public func defaultScrollAnchor(_ anchor: UnitPoint?, for role: ScrollAnchorRole) -> some View {
        anchorsScrolls { $0.roles[role] = .some(anchor) }
    }

    private func anchorsScrolls(_ change: @escaping (Anchoring) -> Void) -> Group {
        let group = group
        return Group { tree in
            // Only this places scroll views that hold no list or lazy stack.
            _ = Windows.of(tree)
            let nodes = tree.render(group)
            nodes.forEach { $0.anchorScrolls(change) }
            return nodes
        }
    }
}
