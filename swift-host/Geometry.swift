import Foundation

/// Takes all the room it is offered and builds its content from that. Its size never depends on what it holds, so the tree
/// finds it first and then runs the closure once. Measure.swift has the sizes.
public struct GeometryReader: View, Primitive {
    public let body: Group

    public init(@ViewBuilder content: @escaping (GeometryProxy) -> Group) {
        body = Group { tree in
            tree.placed(content) { inside in
                var node = Node(kind: "layers", children: inside, layerAlignment: .topLeading)
                node.order(.limits([0, 10, .infinity, 0, 10, .infinity], .topLeading))
                return node
            }
        }
    }
}

extension ViewTree {
    /// What the closure renders, with a mark that knows where it is.
    func located(_ content: (Located) -> [Node]) -> [Node] {
        _ = Geometry.of(self)
        return keep({ $0 ?? Located() }) { (spot: Located) in
            content(spot).map { node in
                var node = node
                node.steps.append(.place(spot))
                return node
            }
        }
    }

    /// Places the screen after each build, for views that depend on it.
    func settles() { _ = Geometry.of(self) }

    /// A view whose content is built once its place is known, and again when it reads a place that changed. The size of
    /// `around` must not depend on that content.
    func placed(_ content: @escaping (GeometryProxy) -> Group, in around: ([Node]) -> Node) -> [Node] {
        let geometry = Geometry.of(self)
        return keep({ $0 ?? Located() }) { (spot: Located) in
            let inside = child(ReaderContent(content: content, proxy: GeometryProxy(spot: spot)), after: spot) { geometry.hold(spot) }
            var node = around(inside)
            node.steps.append(.place(spot))
            return [node]
        }
    }
}

private struct ReaderContent: View {
    let content: (GeometryProxy) -> Group
    let proxy: GeometryProxy
    var body: some View { content(proxy) }
}

public struct GeometryProxy: Sendable {
    let spot: Located

    public var size: CGSize { frame(.local).size }
    public var safeAreaInsets: EdgeInsets {
        MainThread.require(for: "Geometry was read")
        return MainActor.assumeIsolated {
            spot.moves.read()
            return EdgeInsets(top: spot.insets.top, leading: 0, bottom: spot.insets.bottom, trailing: 0)
        }
    }
    public func frame(in space: some CoordinateSpaceProtocol) -> CGRect { frame(space.coordinateSpace) }
    @_disfavoredOverload public func frame(in space: CoordinateSpace) -> CGRect { frame(space) }

    private func frame(_ space: CoordinateSpace) -> CGRect {
        MainThread.require(for: "Geometry was read")
        nonisolated(unsafe) let space = space
        let box = MainActor.assumeIsolated {
            spot.read()
            var box = spot.box
            if space == .local { return Box(x: 0, y: 0, width: box.width, height: box.height) }
            spot.moves.read()
            // A name that no view around has stands for the whole screen.
            if case .named(let name) = space, let named = spot.spaces.last(where: { $0.name == name })?.box {
                (box.x, box.y) = (box.x - named.x, box.y - named.y)
            }
            return box
        }
        return CGRect(x: box.x, y: box.y, width: box.width, height: box.height)
    }
}

public enum CoordinateSpace: Hashable {
    case global, local, named(AnyHashable)
    public var isGlobal: Bool { self == .global }
    public var isLocal: Bool { self == .local }
}
public protocol CoordinateSpaceProtocol { var coordinateSpace: CoordinateSpace { get } }
public struct GlobalCoordinateSpace: CoordinateSpaceProtocol {
    public init() {}
    public var coordinateSpace: CoordinateSpace { .global }
}
public struct LocalCoordinateSpace: CoordinateSpaceProtocol {
    public init() {}
    public var coordinateSpace: CoordinateSpace { .local }
}
public struct NamedCoordinateSpace: CoordinateSpaceProtocol, Equatable {
    nonisolated(unsafe) let name: AnyHashable
    public var coordinateSpace: CoordinateSpace { .named(name) }
    public static func == (a: Self, b: Self) -> Bool { a.name == b.name }
}
extension CoordinateSpaceProtocol where Self == GlobalCoordinateSpace { public static var global: Self { Self() } }
extension CoordinateSpaceProtocol where Self == LocalCoordinateSpace { public static var local: Self { Self() } }
extension CoordinateSpaceProtocol where Self == NamedCoordinateSpace {
    public static func named(_ name: some Hashable) -> Self { Self(name: AnyHashable(name)) }
    /// The nearest scroll view around.
    public static var scrollView: Self { Self(name: AnyHashable(ScrollSpace())) }
}

/// Where a view is, and the named views around it.
final class Located: Placing {
    fileprivate(set) var box = Box(x: 0, y: 0, width: 0, height: 0)
    fileprivate var spaces: [(name: AnyHashable, box: Box)] = []
    fileprivate var insets = (top: 0.0, bottom: 0.0)
    private var room = (width: Scenery.screen.width, height: 778.0)
    /// The size of the scroll view around without its margins, or of the screen without its bars.
    var container: (width: Double, height: Double) {
        moves.read()
        return room
    }
    fileprivate let moves = Source()
    fileprivate(set) var isPlaced = false

    /// Where the view is and where the nearest scroll view around it is, with the way that scrolls.
    var inScrollView: (box: Box, room: Box, axis: Axis)? {
        moves.read()
        guard isPlaced, let space = spaces.last(where: { $0.name.base is ScrollSpace }), let scroll = space.name.base as? ScrollSpace else { return nil }
        return (box, space.box, scroll.axis)
    }
    /// Whether the last look at the screen came across it.
    fileprivate var isFound = false

    override func place(_ new: Box, in scene: Scenery) {
        func differs(_ a: Double, _ b: Double) -> Bool { abs(a - b) > 0.001 }
        let insets = (top: abs(new.y - scene.room.y) < 1 ? scene.room.y - scene.roof : 0,
                      bottom: abs(new.y + new.height - scene.room.y - scene.room.height) < 1
                          ? Scenery.screen.height - scene.room.y - scene.room.height : 0)
        let resized = differs(box.width, new.width) || differs(box.height, new.height)
        let moved = differs(box.x, new.x) || differs(box.y, new.y) || differs(insets.top, self.insets.top)
            || differs(insets.bottom, self.insets.bottom) || spaces.count != scene.spaces.count || differs(room.width, scene.container.width) || differs(room.height, scene.container.height)
            || zip(spaces, scene.spaces).contains { $0.name != $1.name || differs($0.box.x, $1.box.x) || differs($0.box.y, $1.box.y) }
        let isNew = !isPlaced
        isFound = true
        (isPlaced, box, self.insets, spaces, room) = (true, new, insets, scene.spaces, scene.container)
        guard resized || moved || isNew else { return }
        scene.hasMoved = true
        if resized || isNew { changed() }
        moves.changed()
    }
}

private final class NamedSpace: Placing {
    let name: AnyHashable
    init(_ name: AnyHashable) { self.name = name }
    override func place(_ box: Box, in scene: Scenery) { scene.spaces.append((name, box)) }
}

/// Finds the readers of a screen and what they take.
@MainActor final class Geometry: Settling {
    /// Readers whose closure waits for the size.
    private var held: [Located] = []
    private var ready: [Located] = []

    static func of(_ tree: ViewTree) -> Geometry {
        if let geometry = tree.geometry as? Geometry { return geometry }
        let geometry = Geometry()
        tree.geometry = geometry
        return geometry
    }

    func hold(_ spot: Located) { if !held.contains(where: { $0 === spot }) { held.append(spot) } }

    func settle(_ nodes: [Node]) -> Bool {
        for spot in held { spot.isFound = false }
        let scenery = Scenery(nodes, finding: nil, tells: true)
        // The others are rows that are built but out of view. They may come into view without another build.
        let waiting = held.filter(\.isFound)
        held.removeAll { $0.isFound || $0.waiting == nil }
        for spot in waiting {
            spot.isReady = true
            spot.waiting?.wake()
        }
        ready += waiting
        return scenery.hasMoved || !waiting.isEmpty
    }

    func rest() {
        for spot in ready { spot.isReady = false }
        ready = []
    }
}

extension View {
    public func coordinateSpace(_ space: NamedCoordinateSpace) -> some View { modify { $0.steps.append(.place(NamedSpace(space.name))) } }
    public func coordinateSpace(name: some Hashable) -> some View { coordinateSpace(.named(name)) }

    public func onGeometryChange<Value: Equatable>(
        for type: Value.Type, of transform: @escaping (GeometryProxy) -> Value, action: @escaping (_ newValue: Value) -> Void
    ) -> some View {
        onGeometryChange(for: type, of: transform) { _, new in action(new) }
    }

    /// Runs the action when the view appears, and whenever the value changes.
    public func onGeometryChange<Value: Equatable>(
        for type: Value.Type, of transform: @escaping (GeometryProxy) -> Value,
        action: @escaping (_ oldValue: Value, _ newValue: Value) -> Void
    ) -> some View {
        let group = modify { _ in }
        return Group { tree in
            tree.settles()
            return tree.keep({ $0 ?? Watched<Value>() }) { (watched: Watched<Value>) in
                tree.report {
                    tree.render(group).map { node in
                        var node = node
                        node.steps.append(.place(watched.spot))
                        return node
                    }
                } as: {
                    func tell() {
                        let new = transform(GeometryProxy(spot: watched.spot))
                        let old = watched.last
                        watched.last = new
                        action(old ?? new, new)
                    }
                    return Report(appear: tell, update: { _ in
                        watched.last == transform(GeometryProxy(spot: watched.spot)) ? nil : tell
                    }, outerFirst: true, appearsInOrder: true)
                }
            }
        }
    }
}

private final class Watched<Value> {
    let spot = Located()
    var last: Value?
}
