import FoundationEssentials

/// Where a view with a gesture is, and where in it the finger came down.
final class TouchSpot: Placing {
    var box = Box(x: 0, y: 0, width: 0, height: 0)
    var spaces: [(name: AnyHashable, box: Box)] = []
    var finger: (x: Double, y: Double)?

    override func place(_ box: Box, in scene: Scenery) { (self.box, spaces) = (box, scene.spaces) }

    func point(_ space: CoordinateSpace, _ x: Double, _ y: Double) -> CGPoint {
        let origin = switch space {
        case .local: box
        case .named(let name): spaces.last { $0.name == name }?.box
        default: Box?.none
        }
        let from = finger ?? (box.x + box.width / 2, box.y + box.height / 2)
        return CGPoint(x: from.x + x - (origin?.x ?? 0), y: from.y + y - (origin?.y ?? 0))
    }

    /// The middle of the view that the step names, inside the one with the mark if there is one, as Measure.swift places it.
    static func find(_ mark: TouchMark?, _ target: String?, in tree: ViewTree) -> TouchSpot {
        let spot = TouchSpot(), probe = TouchSpot()
        var isFound = false
        func look(_ nodes: [Node], _ isInside: Bool) -> [Node] {
            nodes.map { node in
                var node = node
                let isInside = isInside || node.marks.contains { $0 === mark }
                node.children = node.children.map { look($0, isInside) }
                let isTarget = target == nil ? node.children == nil : node.identifier == target || node.label == target || node.title == target
                let isProbed = isInside && isTarget && !isFound
                isFound = isFound || isProbed
                node.steps = node.steps.flatMap { step -> [LayoutStep] in
                    switch step {
                    case .place(let other) where other === mark: [step, .place(spot)]
                    case .behind(let nodes, let alignment): [.behind(look(nodes, isInside), alignment)]
                    case .front(let nodes, let alignment): [.front(look(nodes, isInside), alignment)]
                    default: [step]
                    }
                }
                if isProbed { node.steps.insert(.place(probe), at: node.labelSteps ?? 0) }
                return node
            }
        }
        _ = Scenery(look(tree.builtNodes, mark == nil), finding: nil, tells: true)
        if isFound { spot.finger = (probe.box.x + probe.box.width / 2, probe.box.y + probe.box.height / 2) }
        return spot
    }

    static func locate(_ play: Play, _ mark: TouchMark, _ target: String?, _ tree: ViewTree) -> PlaceMark {
        let spot = find(mark, target, in: tree)
        if let origin = play.origin {
            let box = origin.mark === mark ? spot.box : find(origin.mark, nil, in: tree).box
            spot.finger = (box.x + origin.x, box.y + origin.y)
        }
        return spot
    }
}

public struct DragGesture: Gesture {
    public typealias Body = Never
    /// The finger rests before it lifts, so it has no speed and the predicted end is where it is.
    public struct Value: Equatable, Sendable {
        public var time: Date
        public var location, startLocation: CGPoint
        public var translation: CGSize { CGSize(width: location.x - startLocation.x, height: location.y - startLocation.y) }
        public var velocity: CGSize { .zero }
        public var predictedEndLocation: CGPoint { location }
        public var predictedEndTranslation: CGSize { translation }
    }
    public var minimumDistance: CGFloat
    public var coordinateSpace: CoordinateSpace

    public init(minimumDistance: CGFloat = 10, coordinateSpace: some CoordinateSpaceProtocol = .local) {
        (self.minimumDistance, self.coordinateSpace) = (minimumDistance, coordinateSpace.coordinateSpace)
    }
    @_disfavoredOverload public init(minimumDistance: CGFloat = 10, coordinateSpace: CoordinateSpace) {
        (self.minimumDistance, self.coordinateSpace) = (minimumDistance, coordinateSpace)
    }

    public func _recognizer() -> _Recognizer<Value> {
        _Recognizer(steps: ["drag"], locate: TouchSpot.locate) { [self] play, start in
            guard play.pair == nil, let touch = play.touch(from: start), let spot = play.spot as? TouchSpot else { return _Moments() }
            let now = play.origin == nil ? Date() : Date(timeIntervalSince1970: 0)
            var places = touch.moves.filter { $0.time > start }
            // After a long press, a drag starts from where the finger first moves to.
            if start <= touch.down { places.insert((touch.down, 0, 0), at: 0) }
            guard let from = places.first else { return _Moments() }
            guard let first = places.firstIndex(where: { place in
                let (x, y) = (place.x - from.x, place.y - from.y)
                return (x * x + y * y).squareRoot() >= minimumDistance
            }) else { return _Moments() }
            let values = places[first...].map { place in
                Value(time: now.addingTimeInterval(place.time), location: spot.point(coordinateSpace, place.x, place.y),
                      startLocation: spot.point(coordinateSpace, from.x, from.y))
            }
            return _Moments(moments: zip(places[first...], values).map { .init(time: $0.time, kind: .changed, value: $1) }
                            + [.init(time: touch.up, kind: touch.cancelled ? .cancelled : .ended, value: values.last)], success: (places[first].time, touch.up))
        }
    }
}

public struct SpatialTapGesture: Gesture {
    public typealias Body = Never
    public struct Value: Equatable, Sendable { public var location: CGPoint }
    public var count: Int
    public var coordinateSpace: CoordinateSpace

    public init(count: Int = 1, coordinateSpace: some CoordinateSpaceProtocol = .local) {
        (self.count, self.coordinateSpace) = (count, coordinateSpace.coordinateSpace)
    }
    @_disfavoredOverload public init(count: Int = 1, coordinateSpace: CoordinateSpace) { (self.count, self.coordinateSpace) = (count, coordinateSpace) }

    public func _recognizer() -> _Recognizer<Value> {
        let tap = TapGesture(count: count)._recognizer()
        return _Recognizer(steps: tap.steps, locate: TouchSpot.locate) { [coordinateSpace] play, start in
            guard let spot = play.spot as? TouchSpot else { return _Moments() }
            return tap.recognize(play, start).map { Value(location: spot.point(coordinateSpace, 0, 0)) }
        }
    }
}

extension View {
    public func onTapGesture(
        count: Int = 1, coordinateSpace: some CoordinateSpaceProtocol = .local, perform action: @escaping (CGPoint) -> Void
    ) -> some View {
        gesture(SpatialTapGesture(count: count, coordinateSpace: coordinateSpace).onEnded { action($0.location) })
    }
    @_disfavoredOverload public func onTapGesture(
        count: Int = 1, coordinateSpace: CoordinateSpace, perform action: @escaping (CGPoint) -> Void
    ) -> some View {
        gesture(SpatialTapGesture(count: count, coordinateSpace: coordinateSpace).onEnded { action($0.location) })
    }
}
