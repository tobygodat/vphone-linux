import Foundation

/// The Foundation for Linux lacks it.
public struct CGVector: Hashable, Codable, Sendable {
    public var dx, dy: CGFloat
    public init(dx: CGFloat = 0, dy: CGFloat = 0) { (self.dx, self.dy) = (dx, dy) }
    public static var zero: Self { Self() }
}

public struct ScrollTarget: Hashable, Sendable {
    public var rect: CGRect
    public var anchor: UnitPoint?
    public init(rect: CGRect, anchor: UnitPoint? = nil) { (self.rect, self.anchor) = (rect, anchor) }
}

/// A check names a distance and no speed, so the velocity is zero.
public struct ScrollTargetBehaviorContext {
    public let originalTarget: ScrollTarget
    public let velocity: CGVector
    public let contentSize, containerSize: CGSize
    public let axes: Axis.Set
    fileprivate let rest: Rest
}

/// What the behaviors here need to know along the way that the view scrolls.
private struct Rest {
    let from: Double, page: Double, end: Double
    /// Where a target stands at the start of the view.
    let stops: [Double]

    /// The next one of `places` on the way from `from` to `to`, or the one nearest to `to` if that is further on.
    func next(_ places: [Double], toward to: Double, isLimited: Bool) -> Double? {
        let ahead = places.filter { to > from ? $0 > from + 0.5 : $0 < from - 0.5 }
        guard to != from, let near = ahead.min(by: { abs($0 - from) < abs($1 - from) }) else { return places.min { abs($0 - to) < abs($1 - to) } }
        return isLimited ? near : ahead.min { abs($0 - to) < abs($1 - to) }
    }
}

public protocol ScrollTargetBehavior {
    typealias TargetContext = ScrollTargetBehaviorContext
    func updateTarget(_ target: inout ScrollTarget, context: TargetContext)
}

extension ScrollTargetBehavior {
    fileprivate func set(_ place: Double?, _ target: inout ScrollTarget, _ context: TargetContext) {
        guard let place else { return }
        if context.axes.contains(.vertical) { target.rect.origin.y = place } else { target.rect.origin.x = place }
    }
    fileprivate func place(_ target: ScrollTarget, _ context: TargetContext) -> Double {
        context.axes.contains(.vertical) ? target.rect.minY : target.rect.minX
    }
}

/// As recorded, a swipe much shorter than the view turns the page, and never more than one. A finger that rests before it lifts would
/// leave the page unless it is past the middle. A check's `scroll` stands for the swipe.
public struct PagingScrollTargetBehavior: ScrollTargetBehavior {
    public init() {}
    public func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        let rest = context.rest
        guard rest.page > 0 else { return }
        let pages = stride(from: 0, to: rest.end, by: rest.page) + [rest.end]
        set(rest.next(Array(pages), toward: place(target, context), isLimited: true), &target, context)
    }
}

/// Stops where a view of the target layout starts.
public struct ViewAlignedScrollTargetBehavior: ScrollTargetBehavior {
    public struct LimitBehavior: Sendable {
        fileprivate let isLimited: Bool?
        /// On an iPhone, a vertical view goes on, and a horizontal one stops at the next view. Both are recorded.
        public static let automatic = Self(isLimited: nil)
        public static let always = Self(isLimited: true), never = Self(isLimited: false), alwaysByOne = Self(isLimited: true)
    }
    private let limit: LimitBehavior
    public init(limitBehavior: LimitBehavior = .automatic) { limit = limitBehavior }

    public func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        let isLimited = limit.isLimited ?? !context.axes.contains(.vertical)
        set(context.rest.next(context.rest.stops, toward: place(target, context), isLimited: isLimited), &target, context)
    }
}

public struct AnyScrollTargetBehavior: ScrollTargetBehavior {
    private let base: any ScrollTargetBehavior
    public init(_ base: some ScrollTargetBehavior) { self.base = base }
    public func updateTarget(_ target: inout ScrollTarget, context: TargetContext) { base.updateTarget(&target, context: context) }
}

extension ScrollTargetBehavior where Self == PagingScrollTargetBehavior { public static var paging: Self { Self() } }
extension ScrollTargetBehavior where Self == ViewAlignedScrollTargetBehavior {
    public static var viewAligned: Self { Self() }
    public static func viewAligned(limitBehavior: ViewAlignedScrollTargetBehavior.LimitBehavior) -> Self { Self(limitBehavior: limitBehavior) }
}

/// A view that a scroll view can stop at.
private struct Stop {
    let id: AnyHashable?
    let start, end: Double
}

/// What the modifiers around a scroll view ask of it.
@MainActor final class ScrollRules: ScrollRuling {
    fileprivate(set) var outer: ScrollRules?
    var behavior: (any ScrollTargetBehavior)?
    var position: (anchor: UnitPoint?, set: (AnyHashable) -> Void)?
    var known: AnyHashable?
    /// The last request of a `ScrollPosition` that was carried out, and for which scroll view.
    var sent: (turn: Int, spot: ScrollSpot)?
    /// Hears of a scroll by hand, before `position` does.
    var moved: (() -> Void)?
    /// Hears of each phase of a scroll by hand.
    var phased: ((ScrollPhase) -> Void)?
    /// The outermost scroll view inside, which the position belongs to.
    fileprivate(set) weak var spot: ScrollSpot?
    fileprivate var stops: [Stop] = []
    fileprivate var stacks: [(holder: ObjectIdentifier, start: Double)] = []

    func claim(_ spot: ScrollSpot) {
        if self.spot == nil { self.spot = spot }
        outer?.claim(spot)
    }

    private var asked: (any ScrollTargetBehavior)? { behavior ?? outer?.asked }
    private func all(of spot: ScrollSpot) -> [ScrollRules] { (self.spot === spot ? [self] : []) + (outer?.all(of: spot) ?? []) }

    func move(_ scroll: ScrollBox, by points: Double, in tree: ViewTree) {
        let all = all(of: scroll.spot)
        func tell(_ phase: ScrollPhase) { for rules in all { rules.phased?(phase) } }
        tell(.interacting)
        defer { tell(.idle) }
        let (from, before) = (scroll.place, scroll.spot.x)
        let stops = find(scroll, in: tree)
        scroll.scroll(by: points)
        if let asked, points != 0 { rest(scroll, asked, from: from, scroll.isVertical ? before : scroll.spot.y, stops) }
        tell(.decelerating)
        for rules in all { rules.moved?() }
        let (first, last) = scroll.isVertical ? (scroll.margins[0], scroll.margins[2]) : (scroll.margins[1], scroll.margins[3])
        let start = scroll.place + first, room = (scroll.isVertical ? scroll.box.height : scroll.box.width) - first - last
        for rules in all where rules.position != nil {
            // The position is the nearest view, also when more of another one shows.
            let part = rules.position!.anchor.map { scroll.isVertical ? $0.y : $0.x } ?? 0, line = start + part * room
            func distance(_ stop: Stop) -> Double { abs(stop.start + part * (stop.end - stop.start) - line) }
            guard let id = stops.min(by: { distance($0) < distance($1) })?.id, id != rules.known else { continue }
            rules.known = id
            rules.position!.set(id)
        }
    }

    private func rest(_ scroll: ScrollBox, _ behavior: any ScrollTargetBehavior, from: Double, _ across: Double, _ stops: [Stop]) {
        let (box, size, isVertical, to) = (scroll.box, scroll.content(), scroll.isVertical, scroll.place)
        let page = isVertical ? box.height : box.width, end = max(0, (isVertical ? size.height : size.width) - page)
        func target(_ place: Double) -> ScrollTarget {
            ScrollTarget(rect: CGRect(x: isVertical ? across : place, y: isVertical ? place : across, width: box.width, height: box.height))
        }
        let margin = isVertical ? scroll.margins[0] : scroll.margins[1]
        var new = target(to)
        behavior.updateTarget(&new, context: ScrollTargetBehaviorContext(
            originalTarget: target(from), velocity: .zero, contentSize: CGSize(width: size.width, height: size.height),
            containerSize: CGSize(width: box.width, height: box.height), axes: isVertical ? .vertical : .horizontal,
            rest: Rest(from: from, page: page, end: end, stops: stops.map { max(0, min($0.start - margin, end)) })))
        let place = isVertical ? new.rect.minY : new.rect.minX
        if place.isFinite { scroll.scroll(by: place - to) }
    }

    /// The views of the target layouts in this scroll view, from its start.
    private func find(_ scroll: ScrollBox, in tree: ViewTree) -> [Stop] {
        (stops, stacks) = ([], [])
        let scene = Scenery(tree.builtNodes, finding: nil, tells: true)
        for case let holding as Holding in scene.holdings {
            guard let start = stacks.first(where: { $0.holder == holding.key })?.start else { continue }
            for spot in holding.spots where spot.end > spot.start { stops.append(Stop(id: spot.marks.first?.id, start: start + spot.start, end: start + spot.end)) }
        }
        return stops.sorted { $0.start < $1.start }
    }
}

/// Tells the rules of the scroll view around where a view of a target layout is.
private final class StopMark: Placing {
    private let id: AnyHashable?, holder: ObjectIdentifier?
    init(_ id: AnyHashable?, holder: ObjectIdentifier? = nil) { (self.id, self.holder) = (id, holder) }

    override func place(_ box: Box, in scene: Scenery) {
        guard let scroll = scene.scrolls.last(where: { $0.isPlacing }), let rules = scroll.spot.rules as? ScrollRules else { return }
        let start = scroll.isVertical ? box.y - scroll.box.y + scroll.spot.y : box.x - scroll.box.x + scroll.spot.x
        if let holder { rules.stacks.append((holder, start)) } else {
            rules.stops.append(Stop(id: id, start: start, end: start + (scroll.isVertical ? box.height : box.width)))
        }
    }
}

extension View {
    func ruled(_ change: @escaping (ScrollRules, ViewTree) -> Void, after: @escaping (ScrollRules, ViewTree) -> Void = { _, _ in }) -> Group {
        let group = group
        return Group { tree in
            tree.keep({ $0 ?? ScrollRules() }) { (rules: ScrollRules) in
                rules.outer = tree.environment[.scrollRules, default: ScrollRuling?.none] as? ScrollRules
                // A screen without a list or lazy stack doesn't scroll otherwise.
                _ = Windows.of(tree)
                change(rules, tree)
                var environment = tree.environment
                environment[.scrollRules, default: ScrollRuling?.none] = rules
                let nodes = tree.with(environment) { tree.render(group) }
                if let found = nodes.lazy.compactMap(\.outerSpot).first { rules.spot = found }
                after(rules, tree)
                return nodes
            }
        }
    }

    public func scrollTargetBehavior(_ behavior: some ScrollTargetBehavior) -> some View { ruled({ rules, _ in rules.behavior = behavior }) }

    /// Follows the first view of the target layout in sight, or the one at the anchor, and scrolls to a view that the app names.
    public func scrollPosition<ID: Hashable>(id: Binding<ID?>, anchor: UnitPoint? = nil) -> some View {
        ruled({ rules, tree in
            tree.namesCells = true
            rules.position = (anchor, { id.wrappedValue = $0.base as? ID })
        }, after: { rules, tree in
            let value = id.wrappedValue.map { AnyHashable($0) }
            guard rules.known != value else { return }
            rules.known = value
            if let value, let spot = rules.spot { Windows.of(tree).scroll(spot, to: value, anchor: anchor) }
        })
    }

    /// The views in this stack or grid are what a scroll view stops at.
    public func scrollTargetLayout(isEnabled: Bool = true) -> some View {
        let group = group
        return Group { tree in
            guard isEnabled else { return tree.render(group) }
            tree.namesCells = true
            return tree.render(group).map { node in
                var node = node
                if let holder = node.holder { node.steps.append(.place(StopMark(nil, holder: holder))) } else {
                    node.children = node.children?.map { child in
                        var child = child
                        if child.kind != "spacer" { child.steps.append(.place(StopMark(child.cell?.id))) }
                        return child
                    }
                }
                return node
            }
        }
    }
}

private extension Node {
    /// The scroll view in this one, which may be another than before.
    var outerSpot: ScrollSpot? { spot ?? children?.lazy.compactMap(\.outerSpot).first }
}

public enum ScrollPhase: Hashable, Sendable {
    case idle, tracking, interacting, decelerating, animating
    public var isScrolling: Bool { self != .idle }
}
