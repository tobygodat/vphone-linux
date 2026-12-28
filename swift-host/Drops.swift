import Foundation

// Drag and drop between the views of an app. Only apps that use it link this file. A check does all of it in one step,
// `["drop", "Card", "Trash"]`. NSItemProvider and the older modifiers are in frameworks/VPhoneDrops.

/// Something that carries what is dragged in another form.
@_spi(Resources) @MainActor public protocol DragCarrier { func carried<Value: Transferable>(as type: Value.Type) -> Value? }

/// What a view does with something dragged over it.
@_spi(Resources) @MainActor public struct DropTarget {
    let takes: (Any) -> Bool, entered: (Any, CGPoint) -> Void
    /// Returns whether the view still wants it.
    let updated: (Any, CGPoint) -> Bool
    let dropped: (Any, CGPoint) -> Bool, exited: (Any, CGPoint) -> Void
    public init(
        takes: @escaping (Any) -> Bool, entered: @escaping (Any, CGPoint) -> Void, updated: @escaping (Any, CGPoint) -> Bool = { _, _ in true },
        dropped: @escaping (Any, CGPoint) -> Bool, exited: @escaping (Any, CGPoint) -> Void
    ) { (self.takes, self.entered, self.updated, self.dropped, self.exited) = (takes, entered, updated, dropped, exited) }
}

private final class DragMark: PlaceMark {
    let load: () -> Any
    init(_ load: @escaping () -> Any) { self.load = load }
}
private final class DropMark: PlaceMark {
    let target: DropTarget, spot: Located
    init(_ target: DropTarget, _ spot: Located) { (self.target, self.spot) = (target, spot) }
}

private enum DropPlay {
    /// The innermost mark around the view with this name.
    @MainActor static func find<Mark: PlaceMark>(_ name: String, _ nodes: [Node], _ outer: Mark? = nil) -> (known: Bool, mark: Mark?) {
        var known = false
        for node in nodes where !node.isHidden {
            var own: Mark?
            for case .place(let mark as Mark) in node.steps where own == nil { own = mark }
            let mark = own ?? outer
            if node.identifier == name || node.label == name || node.title == name {
                known = true
                if let mark { return (true, mark) }
            }
            let inside = find(name, node.children ?? [], mark)
            known = known || inside.known
            if inside.mark != nil { return inside }
        }
        return (known, nil)
    }

    @MainActor static func perform(_ step: [String], in tree: [Node], on root: ViewTree) -> String? {
        let (from, to): ((known: Bool, mark: DragMark?), (known: Bool, mark: DropMark?)) = (find(step[1], tree), find(step[2], tree))
        guard from.known else { return "Nothing named \(step[1].debugDescription) to drag" }
        guard let drag = from.mark else { return "\(step[1]) can't be dragged" }
        guard to.known else { return "Nothing named \(step[2].debugDescription) to drop on" }
        guard let target = to.mark?.target, let box = to.mark?.spot.box else { return "Nothing can be dropped on \(step[2])" }
        let place = CGPoint(x: box.width / 2, y: box.height / 2), load = drag.load()
        // As when a finger lifts over a view that doesn't want it, nothing happens.
        guard target.takes(load) else { return nil }
        target.entered(load, place)
        _ = Host.settled(root)
        guard target.updated(load, place) else {
            target.exited(load, place)
            return nil
        }
        _ = target.dropped(load, place)
        return nil
    }
}

extension View {
    @_spi(Resources) public func dragged(_ load: @escaping () -> Any) -> some View {
        DropStep.perform = DropPlay.perform
        return modify { $0.steps.append(.place(DragMark(load))) }
    }
    @_spi(Resources) public func dropping(_ target: DropTarget) -> some View {
        DropStep.perform = DropPlay.perform
        let group = group
        return Group { tree in
            tree.located { spot in
                tree.render(group).map { node in
                    var node = node
                    node.steps.append(.place(DropMark(target, spot)))
                    return node
                }
            }
        }
    }

    public func draggable<Payload: Transferable>(_ payload: @autoclosure @escaping () -> Payload) -> some View { dragged { payload() } }
    /// The preview shows only while a finger drags it.
    public func draggable<Payload: Transferable>(_ payload: @autoclosure @escaping () -> Payload, @ViewBuilder preview: () -> Group) -> some View {
        dragged { payload() }
    }
    public func dropDestination<Payload: Transferable>(
        for type: Payload.Type = Payload.self, action: @escaping (_ items: [Payload], _ location: CGPoint) -> Bool,
        isTargeted: @escaping (Bool) -> Void = { _ in }
    ) -> some View {
        func value(_ load: Any) -> Payload? { load as? Payload ?? (load as? any DragCarrier)?.carried(as: type) }
        return dropping(DropTarget(takes: { value($0) != nil }, entered: { _, _ in isTargeted(true) }, dropped: { load, place in
            isTargeted(false)
            return value(load).map { action([$0], place) } ?? false
        }, exited: { _, _ in isTargeted(false) }))
    }
}
