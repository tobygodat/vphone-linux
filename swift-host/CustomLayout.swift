/// A container that sizes and places its views with the app's own code. Measure.swift asks it while the app runs, and the tree
/// takes the answers along for cells.py, which draws them.
public protocol Layout: Animatable, Sendable {
    associatedtype Cache = Void
    typealias Subviews = LayoutSubviews
    static var layoutProperties: LayoutProperties { get }
    func makeCache(subviews: Subviews) -> Cache
    func updateCache(_ cache: inout Cache, subviews: Subviews)
    func spacing(subviews: Subviews, cache: inout Cache) -> ViewSpacing
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache)
}
extension Layout {
    public static var layoutProperties: LayoutProperties { LayoutProperties() }
    public func updateCache(_ cache: inout Cache, subviews: Subviews) { cache = makeCache(subviews: subviews) }
    public func spacing(subviews: Subviews, cache: inout Cache) -> ViewSpacing {
        subviews.reduce(into: ViewSpacing(([], []))) { $0.formUnion($1.spacing) }
    }
    @MainActor @preconcurrency public func callAsFunction(@ViewBuilder _ content: () -> Group) -> some View {
        if let own = self as? any StackLayout { return own.around(content()) }
        let content = content()
        return Group { tree in
            tree.settles()
            var node = Node(kind: "layers", children: tree.render(content), layerAlignment: .center, ordered: true)
            node.list = ArrangingNote { ArrangedBox(self, $0) }
            return [node]
        }
    }
}
extension Layout where Cache == Void {
    public func makeCache(subviews: Subviews) {}
}

public struct LayoutProperties: Sendable {
    public var stackOrientation: Axis?
    public init() {}
}

/// A value that a view tells the layout around it.
public protocol LayoutValueKey {
    associatedtype Value
    static var defaultValue: Value { get }
}
extension View {
    public func layoutValue<Key: LayoutValueKey>(key: Key.Type, value: Key.Value) -> some View {
        modify { $0.order(.place(LayoutValue(key, value))) }
    }
}
private final class LayoutValue: Placing {
    nonisolated let key: ObjectIdentifier
    nonisolated(unsafe) let value: Any
    init<Key: LayoutValueKey>(_ key: Key.Type, _ value: Key.Value) { (self.key, self.value) = (ObjectIdentifier(key), value) }
}

/// The room that views like to leave to each other.
public struct ViewSpacing: Sendable {
    var ends: (EdgeKind, EdgeKind)
    init(_ ends: (EdgeKind, EdgeKind)) { self.ends = ends }
    public init() { ends = (.box, .box) }
    public static let zero = Self(([], []))
    public mutating func formUnion(_ other: Self, edges: Edge.Set = .all) {
        if edges.contains(.top) { ends.0.formUnion(other.ends.0) }
        if edges.contains(.bottom) { ends.1.formUnion(other.ends.1) }
    }
    public func union(_ other: Self, edges: Edge.Set = .all) -> Self {
        var result = self
        result.formUnion(other, edges: edges)
        return result
    }
    public func distance(to next: Self, along axis: Axis) -> CGFloat {
        if axis == .vertical { return EdgeKind.gap(ends.1, next.ends.0) }
        return ends.1.isEmpty || next.ends.0.isEmpty ? 0 : 8
    }
}

/// The size of a view and where its guides are.
public struct ViewDimensions: Equatable, Sendable {
    public let width, height: CGFloat
    let bases: [CGFloat]
    public subscript(guide: HorizontalAlignment) -> CGFloat { width * Alignment(horizontal: guide, vertical: .center).part.0 }
    public subscript(guide: VerticalAlignment) -> CGFloat {
        switch guide {
        case .firstTextBaseline: bases[0]
        case .lastTextBaseline: bases[1]
        default: height * Alignment(horizontal: .center, vertical: guide).part.1
        }
    }
}

/// One of the views in a layout. Only the main thread asks for sizes, as on iOS.
public struct LayoutSubview: Equatable, @unchecked Sendable {
    fileprivate let box: Sized, steps: [LayoutStep], arranged: Arranged, index: Int

    public static func == (a: Self, b: Self) -> Bool { a.box === b.box }
    public var priority: Double { MainActor.assumeIsolated { box.priority } }
    public var spacing: ViewSpacing { MainActor.assumeIsolated { ViewSpacing(box.ends) } }
    public subscript<Key: LayoutValueKey>(key: Key.Type) -> Key.Value {
        for case .place(let mark as LayoutValue) in steps.reversed() where mark.key == ObjectIdentifier(key) {
            return mark.value as! Key.Value
        }
        return Key.defaultValue
    }
    public func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize {
        MainActor.assumeIsolated {
            let size = box.size(proposal.across, proposal.down)
            return CGSize(width: size.width, height: size.height)
        }
    }
    public func dimensions(in proposal: ProposedViewSize) -> ViewDimensions {
        let size = sizeThatFits(proposal)
        return MainActor.assumeIsolated {
            ViewDimensions(width: size.width, height: size.height, bases: [false, true].map {
                box.baseline(proposal.across, proposal.down, last: $0).map { CGFloat($0) } ?? size.height
            })
        }
    }
    public func place(at position: CGPoint, anchor: UnitPoint = .topLeading, proposal: ProposedViewSize) {
        MainActor.assumeIsolated { arranged.spots[index] = (position, anchor, proposal) }
    }
}

public struct LayoutSubviews: RandomAccessCollection, Equatable, Sendable {
    fileprivate let views: ArraySlice<LayoutSubview>
    fileprivate init(views: ArraySlice<LayoutSubview>) { self.views = views }
    public var layoutDirection: LayoutDirection { .leftToRight }
    public var startIndex: Int { views.startIndex }
    public var endIndex: Int { views.endIndex }
    public subscript(index: Int) -> LayoutSubview { views[index] }
    public subscript(bounds: Range<Int>) -> LayoutSubviews { LayoutSubviews(views: views[bounds]) }
    public subscript(indices: some Sequence<Int>) -> LayoutSubviews { LayoutSubviews(views: indices.map { views[$0] }[...]) }
}

extension ProposedViewSize {
    fileprivate init(_ width: Double?, _ height: Double?) { self.init(width: width.map { CGFloat($0) }, height: height.map { CGFloat($0) }) }
    fileprivate var across: Double? { width.map { Double($0) } }
    fileprivate var down: Double? { height.map { Double($0) } }
}

/// Where the layout put each view last.
@MainActor fileprivate final class Arranged {
    var spots: [Int: (point: CGPoint, anchor: UnitPoint, proposal: ProposedViewSize)] = [:]
}

/// The answers of a layout, as JSON.
private final class ArrangingNote: Note, RowMeasuring {
    private let make: @MainActor ([(Sized, [LayoutStep])]) -> ArrangingBox
    private var box: ArrangingBox?
    init(_ make: @escaping @MainActor ([(Sized, [LayoutStep])]) -> ArrangingBox) { self.make = make }

    func box(_ node: Node, _ face: Typeface, in measurer: Measurer) -> Sized {
        let children = (node.children ?? []).flatMap { $0.isSection ? $0.children ?? [] : [$0] }
        let box = make(children.map { (measurer.view($0, face), $0.steps) })
        self.box = box
        return box
    }

    override func json() -> String {
        let box = box
        return MainActor.assumeIsolated { box?.json ?? "" }
    }
}

private class ArrangingBox: Sized {
    var asked: [(offer: [Double?], size: Size)] = []
    var spots: [(x: Double, y: Double, anchor: UnitPoint, width: Double?, height: Double?)] = []

    var json: String {
        func number(_ value: Double?) -> String { value.map { $0.isInfinite ? "\"infinity\"" : "\($0)" } ?? "null" }
        let sizes = asked.map { "[\(number($0.offer[0])),\(number($0.offer[1])),\(number($0.size.width)),\(number($0.size.height))]" }
        let places = spots.map { "[\($0.x),\($0.y),\($0.anchor.x),\($0.anchor.y),\(number($0.width)),\(number($0.height))]" }
        return ",\"arranged\":[[\(sizes.joined(separator: ","))],[\(places.joined(separator: ","))]]"
    }
}

private final class ArrangedBox<Own: Layout>: ArrangingBox {
    private let layout: Own, children: [Sized], arranged = Arranged(), subviews: LayoutSubviews
    private var cache: Own.Cache

    init(_ layout: Own, _ views: [(Sized, [LayoutStep])]) {
        (self.layout, children) = (layout, views.map(\.0))
        let arranged = arranged
        subviews = LayoutSubviews(views: views.enumerated().map { LayoutSubview(box: $1.0, steps: $1.1, arranged: arranged, index: $0) }[...])
        cache = layout.makeCache(subviews: subviews)
        super.init()
        ends = layout.spacing(subviews: subviews, cache: &cache).ends
    }

    override func measure(_ width: Double?, _ height: Double?) -> Size {
        let size = layout.sizeThatFits(proposal: ProposedViewSize(width, height), subviews: subviews, cache: &cache)
        func real(_ value: CGFloat) -> Double { value > 0 ? value : 0 }
        let own = Size(width: real(size.width), height: real(size.height))
        asked.append(([width, height], own))
        return own
    }

    override func place(_ x: Double, _ y: Double, _ width: Double?, _ height: Double?, in scene: Scenery) {
        let own = size(width, height), proposal = ProposedViewSize(width, height)
        arranged.spots = [:]
        layout.placeSubviews(in: CGRect(x: x, y: y, width: own.width, height: own.height), proposal: proposal, subviews: subviews, cache: &cache)
        // A view that the layout doesn't place stands in the middle.
        spots = children.indices.map { index in
            let spot = arranged.spots[index] ?? (CGPoint(x: x + own.width / 2, y: y + own.height / 2), .center, proposal)
            return (spot.point.x - x, spot.point.y - y, spot.anchor, spot.proposal.across, spot.proposal.down)
        }
        for (child, spot) in zip(children, spots) {
            let size = child.size(spot.width, spot.height)
            child.put(x + spot.x - size.width * spot.anchor.x, y + spot.y - size.height * spot.anchor.y, spot.width, spot.height, in: scene)
        }
    }
}

/// A stack or grid as a layout. Called with views, it is the usual one. A layout that contains it asks its box.
private protocol StackLayout: Layout {
    @MainActor func around(_ content: Group) -> Group
}

public struct HStackLayout: StackLayout {
    public var alignment: VerticalAlignment
    public var spacing: CGFloat?
    public init(alignment: VerticalAlignment = .center, spacing: CGFloat? = nil) { (self.alignment, self.spacing) = (alignment, spacing) }
    func around(_ content: Group) -> Group { HStack(alignment: alignment, spacing: spacing.map { Double($0) }) { content }.body }
    @MainActor private func box(_ subviews: Subviews) -> StackBox {
        StackBox(isRow: true, subviews.map(\.box), gap: spacing.map { Double($0) }, alignment: Alignment(horizontal: .center, vertical: alignment).part.1,
                 last: alignment == .firstTextBaseline ? false : alignment == .lastTextBaseline ? true : nil)
    }
    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        MainActor.assumeIsolated { box(subviews).fitted(proposal) }
    }
    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        MainActor.assumeIsolated { box(subviews).place(subviews, in: bounds, proposal) }
    }
}

public struct VStackLayout: StackLayout {
    public var alignment: HorizontalAlignment
    public var spacing: CGFloat?
    public init(alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil) { (self.alignment, self.spacing) = (alignment, spacing) }
    func around(_ content: Group) -> Group { VStack(alignment: alignment, spacing: spacing.map { Double($0) }) { content }.body }
    @MainActor private func box(_ subviews: Subviews) -> StackBox {
        StackBox(isRow: false, subviews.map(\.box), gap: spacing.map { Double($0) }, alignment: Alignment(horizontal: alignment, vertical: .center).part.0)
    }
    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        MainActor.assumeIsolated { box(subviews).fitted(proposal) }
    }
    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        MainActor.assumeIsolated { box(subviews).place(subviews, in: bounds, proposal) }
    }
}

extension StackBox {
    fileprivate func fitted(_ proposal: ProposedViewSize) -> CGSize {
        let size = size(proposal.across, proposal.down)
        return CGSize(width: size.width, height: size.height)
    }
    fileprivate func place(_ subviews: LayoutSubviews, in bounds: CGRect, _ proposal: ProposedViewSize) {
        for (view, spot) in zip(subviews, spots(proposal.across, proposal.down)) {
            view.place(at: CGPoint(x: bounds.minX + spot.x, y: bounds.minY + spot.y),
                       proposal: ProposedViewSize(spot.width, spot.height))
        }
    }
}

public struct ZStackLayout: StackLayout {
    public var alignment: Alignment
    public init(alignment: Alignment = .center) { self.alignment = alignment }
    func around(_ content: Group) -> Group { ZStack(alignment: alignment) { content }.body }
    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(proposal) }
        return CGSize(width: sizes.map(\.width).max() ?? 0, height: sizes.map(\.height).max() ?? 0)
    }
    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let anchor = UnitPoint(x: alignment.part.0, y: alignment.part.1)
        for view in subviews {
            view.place(at: CGPoint(x: bounds.minX + bounds.width * anchor.x, y: bounds.minY + bounds.height * anchor.y), anchor: anchor, proposal: proposal)
        }
    }
}

public struct GridLayout: StackLayout {
    public var alignment: Alignment
    public var horizontalSpacing, verticalSpacing: CGFloat?
    public init(alignment: Alignment = .center, horizontalSpacing: CGFloat? = nil, verticalSpacing: CGFloat? = nil) {
        (self.alignment, self.horizontalSpacing, self.verticalSpacing) = (alignment, horizontalSpacing, verticalSpacing)
    }
    func around(_ content: Group) -> Group {
        Grid(alignment: alignment, horizontalSpacing: horizontalSpacing.map { Double($0) }, verticalSpacing: verticalSpacing.map { Double($0) }) { content }.body
    }
    /// The views that another layout hands on stand below each other, as they do in a grid without rows.
    private var column: VStackLayout { VStackLayout(alignment: alignment.horizontal, spacing: verticalSpacing) }
    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        column.sizeThatFits(proposal: proposal, subviews: subviews, cache: &cache)
    }
    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        column.placeSubviews(in: bounds, proposal: proposal, subviews: subviews, cache: &cache)
    }
}

/// Any layout. Views in it keep their state when it changes to another one.
public struct AnyLayout: Layout {
    private let layout: any Layout
    public init(_ layout: some Layout) { self.layout = (layout as? AnyLayout)?.layout ?? layout }

    @MainActor @preconcurrency public func callAsFunction(@ViewBuilder _ content: () -> Group) -> some View {
        func open(_ layout: some Layout) -> Group { layout(content).group }
        return open(layout)
    }

    public func makeCache(subviews: Subviews) -> Any {
        func make(_ layout: some Layout) -> Any { layout.makeCache(subviews: subviews) }
        return make(layout)
    }
    private func with<Result>(_ cache: inout Any, _ use: (any Cached) -> Result) -> Result {
        func open<Own: Layout>(_ layout: Own) -> Result {
            let kept = CachedLayout(layout: layout, cache: cache as! Own.Cache)
            defer { cache = kept.cache }
            return use(kept)
        }
        return open(layout)
    }
    public func spacing(subviews: Subviews, cache: inout Any) -> ViewSpacing { with(&cache) { $0.spacing(subviews) } }
    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Any) -> CGSize {
        with(&cache) { $0.size(proposal, subviews) }
    }
    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Any) {
        with(&cache) { $0.place(bounds, proposal, subviews) }
    }
}
private protocol Cached {
    func spacing(_ subviews: LayoutSubviews) -> ViewSpacing
    func size(_ proposal: ProposedViewSize, _ subviews: LayoutSubviews) -> CGSize
    func place(_ bounds: CGRect, _ proposal: ProposedViewSize, _ subviews: LayoutSubviews)
}
private final class CachedLayout<Own: Layout>: Cached {
    let layout: Own
    var cache: Own.Cache
    init(layout: Own, cache: Own.Cache) { (self.layout, self.cache) = (layout, cache) }
    func spacing(_ subviews: LayoutSubviews) -> ViewSpacing { layout.spacing(subviews: subviews, cache: &cache) }
    func size(_ proposal: ProposedViewSize, _ subviews: LayoutSubviews) -> CGSize {
        layout.sizeThatFits(proposal: proposal, subviews: subviews, cache: &cache)
    }
    func place(_ bounds: CGRect, _ proposal: ProposedViewSize, _ subviews: LayoutSubviews) {
        layout.placeSubviews(in: bounds, proposal: proposal, subviews: subviews, cache: &cache)
    }
}
