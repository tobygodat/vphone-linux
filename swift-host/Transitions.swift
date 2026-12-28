import struct Foundation.CGSize

/// How a view comes and goes. Without a check that pumps, it is there or not.
public struct AnyTransition: Sendable {
    /// What the view looks like while it is away, from its usual look outwards.
    enum Look: Sendable {
        case fade
        case move(Edge)
        case scale(Double, UnitPoint)
        case offset(Double, Double)
        case blur(Double)
        /// The steps that a modifier of the app adds, away and in place.
        case modifier(@MainActor @Sendable (Group) -> Group, @MainActor @Sendable (Group) -> Group)
    }

    private var arrival: [Look]
    private var departure: [Look]
    private var arrivalAnimation: Animation?
    private var departureAnimation: Animation?

    private init(_ arrival: [Look], _ departure: [Look]) { (self.arrival, self.departure) = (arrival, departure) }
    private init(_ looks: Look...) { self.init(looks, looks) }

    public static let identity = AnyTransition()
    public static let opacity = AnyTransition(.fade)
    public static let scale = scale(scale: 0)
    public static let slide = AnyTransition([.move(.leading)], [.move(.trailing)])
    public static let blurReplace = AnyTransition(.fade, .blur(10), .scale(0.9, .center))

    public static func scale(scale: Double, anchor: UnitPoint = .center) -> AnyTransition { AnyTransition(.scale(scale, anchor)) }
    public static func move(edge: Edge) -> AnyTransition { AnyTransition(.move(edge)) }
    public static func push(from edge: Edge) -> AnyTransition {
        let across: Edge = switch edge { case .top: .bottom; case .bottom: .top; case .leading: .trailing; case .trailing: .leading }
        return AnyTransition([.fade, .move(edge)], [.fade, .move(across)])
    }
    public static func offset(x: Double = 0, y: Double = 0) -> AnyTransition { AnyTransition(.offset(x, y)) }
    @_alwaysEmitIntoClient public static func offset(_ offset: CGSize) -> AnyTransition {
        .offset(x: Double(offset.width), y: Double(offset.height))
    }
    public static func modifier<E: ViewModifier & Sendable>(active: E, identity: E) -> AnyTransition {
        AnyTransition(.modifier({ active._apply(to: $0) }, { identity._apply(to: $0) }))
    }
    public static func asymmetric(insertion: AnyTransition, removal: AnyTransition) -> AnyTransition {
        var both = AnyTransition(insertion.arrival, removal.departure)
        (both.arrivalAnimation, both.departureAnimation) = (insertion.arrivalAnimation, removal.departureAnimation)
        return both
    }

    public func combined(with other: AnyTransition) -> AnyTransition {
        var both = AnyTransition(arrival + other.arrival, departure + other.departure)
        both.arrivalAnimation = other.arrivalAnimation ?? arrivalAnimation
        both.departureAnimation = other.departureAnimation ?? departureAnimation
        return both
    }
    public func animation(_ animation: Animation?) -> AnyTransition {
        var copy = self
        (copy.arrivalAnimation, copy.departureAnimation) = (animation, animation)
        return copy
    }

    #if VPHONE_EVENTUALLY
    /// Leaves the looks on the nodes for the drawing of moments. Nothing else reads them.
    @MainActor func mark(_ group: Group) -> Group {
        Group { tree in
            var nodes = tree.render(group)
            let note = Transit(
                arrival: arrival.map { $0.json(in: tree) }, departure: departure.map { $0.json(in: tree) },
                arrivalAnimation: arrivalAnimation, departureAnimation: departureAnimation)
            for i in nodes.indices where nodes[i].transit == nil { nodes[i].transit = note }
            return nodes
        }
    }
    #endif
}

#if VPHONE_EVENTUALLY
final class Transit {
    let arrival: [String], departure: [String]
    let arrivalAnimation: Animation?, departureAnimation: Animation?
    init(arrival: [String], departure: [String], arrivalAnimation: Animation?, departureAnimation: Animation?) {
        (self.arrival, self.departure) = (arrival, departure)
        (self.arrivalAnimation, self.departureAnimation) = (arrivalAnimation, departureAnimation)
    }
}

extension AnyTransition.Look {
    @MainActor fileprivate func json(in tree: ViewTree) -> String {
        switch self {
        case .fade: return "[\"opacity\",0]"
        case .move(let edge): return "[\"move\",\"\(edge)\"]"
        case .scale(let scale, let anchor): return "[\"scale\",\(scale),\(scale),\(anchor.x),\(anchor.y)]"
        case .offset(let x, let y): return "[\"offset\",\(x),\(y)]"
        case .blur(let radius): return "[\"blur\",\(radius)]"
        case .modifier(let active, let identity):
            func steps(_ change: (Group) -> Group) -> String {
                let nodes = tree.render(change(Group([Node(kind: "fill")])), id: "transition")
                var json = "["
                for step in nodes.first?.steps ?? [] { if json.count > 1 { json += "," }; try? json.appendStep(step) }
                return json + "]"
            }
            return "[\"modifier\",\(steps(active)),\(steps(identity))]"
        }
    }
}
#endif
