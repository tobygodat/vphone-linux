import Foundation

/// Where a scroll view should go, or where a person left it.
public struct ScrollPosition: Equatable, Sendable {
    fileprivate enum Target: Equatable, Sendable {
        case none, edge(Edge), place(x: CGFloat?, y: CGFloat?)
        case view(Shown, UnitPoint?)
    }
    /// The type of the ID is kept as the app gave it.
    fileprivate struct Shown: Equatable, @unchecked Sendable { let id: AnyHashable }

    fileprivate var target: Target
    /// Tells two requests for the same place apart.
    fileprivate var turn = 0
    public fileprivate(set) var isPositionedByUser = false

    private init(_ target: Target) { self.target = target }
    public init(idType: (some Hashable & Sendable).Type) { self.init(.none) }
    public init() { self.init(.none) }
    public init(id: some Hashable & Sendable, anchor: UnitPoint? = nil) { self.init(.view(Shown(id: AnyHashable(id)), anchor)) }
    public init(idType: (some Hashable & Sendable).Type, edge: Edge) { self.init(.edge(edge)) }
    public init(edge: Edge) { self.init(.edge(edge)) }
    public init(idType: (some Hashable & Sendable).Type, point: CGPoint) { self.init(.place(x: point.x, y: point.y)) }
    public init(point: CGPoint) { self.init(.place(x: point.x, y: point.y)) }
    public init(idType: (some Hashable & Sendable).Type, x: CGFloat, y: CGFloat) { self.init(.place(x: x, y: y)) }
    public init(x: CGFloat, y: CGFloat) { self.init(.place(x: x, y: y)) }
    public init(idType: (some Hashable & Sendable).Type, x: CGFloat) { self.init(.place(x: x, y: nil)) }
    public init(x: CGFloat) { self.init(.place(x: x, y: nil)) }
    public init(idType: (some Hashable & Sendable).Type, y: CGFloat) { self.init(.place(x: nil, y: y)) }
    public init(y: CGFloat) { self.init(.place(x: nil, y: y)) }

    private mutating func go(_ new: Target) { (target, turn, isPositionedByUser) = (new, turn + 1, false) }
    public mutating func scrollTo(id: some Hashable & Sendable, anchor: UnitPoint? = nil) { go(.view(Shown(id: AnyHashable(id)), anchor)) }
    public mutating func scrollTo(edge: Edge) { go(.edge(edge)) }
    public mutating func scrollTo(point: CGPoint) { go(.place(x: point.x, y: point.y)) }
    public mutating func scrollTo(x: CGFloat, y: CGFloat) { go(.place(x: x, y: y)) }
    public mutating func scrollTo(x: CGFloat) { go(.place(x: x, y: nil)) }
    public mutating func scrollTo(y: CGFloat) { go(.place(x: nil, y: y)) }

    public var edge: Edge? { if case .edge(let edge) = target { edge } else { nil } }
    public var x: CGFloat? { if case .place(let x, _) = target { x } else { nil } }
    public var y: CGFloat? { if case .place(_, let y) = target { y } else { nil } }
    public var point: CGPoint? { if let x, let y { CGPoint(x: x, y: y) } else { nil } }
    public var viewID: (any Hashable & Sendable)? {
        guard case .view(let shown, _) = target else { return nil }
        // `Sendable` leaves no trace at runtime, so a cast can't ask for it.
        return unsafeBitCast(shown.id.base as! any Hashable, to: (any Hashable & Sendable).self)
    }
    public func viewID<T: Hashable & Sendable>(type: T.Type) -> T? {
        guard case .view(let shown, _) = target else { return nil }
        return shown.id.base as? T
    }
}

public struct ScrollGeometry: Equatable, Sendable {
    /// Where the visible part starts. Margins and bars before the content make it negative.
    public var contentOffset: CGPoint
    public var contentSize: CGSize
    public var contentInsets: EdgeInsets
    public var containerSize: CGSize
    public private(set) var bounds: CGRect
    public var visibleRect: CGRect { CGRect(x: contentOffset.x, y: contentOffset.y, width: bounds.width, height: bounds.height) }

    public init(contentOffset: CGPoint, contentSize: CGSize, contentInsets: EdgeInsets, containerSize: CGSize) {
        (self.contentOffset, self.contentSize, self.contentInsets, self.containerSize) = (contentOffset, contentSize, contentInsets, containerSize)
        bounds = CGRect(x: contentOffset.x, y: contentOffset.y, width: containerSize.width + contentInsets.leading + contentInsets.trailing,
                        height: containerSize.height + contentInsets.top + contentInsets.bottom)
    }

    @MainActor fileprivate init(_ scroll: ScrollBox) {
        let (margins, box, all) = (scroll.margins, scroll.box, scroll.content())
        let size = CGSize(width: max(0, all.width - margins[1] - margins[3]), height: max(0, all.height - margins[0] - margins[2]))
        let bars = scroll.bars
        var insets = EdgeInsets(top: margins[0] + bars.top, leading: margins[1], bottom: margins[2] + bars.bottom, trailing: margins[3])
        let container = CGSize(width: box.width - margins[1] - margins[3], height: box.height - margins[0] - margins[2])
        // Content that an anchor holds away from the start is reported as an inset, as recorded.
        insets.top += max(0, -scroll.spot.y)
        insets.leading += max(0, -scroll.spot.x)
        self.init(contentOffset: CGPoint(x: scroll.spot.x - margins[1], y: scroll.spot.y - margins[0] - bars.top), contentSize: size, contentInsets: insets, containerSize: container)
    }
}

public struct ScrollPhaseChangeContext {
    public let geometry: ScrollGeometry
    /// A check names a distance and no speed.
    public var velocity: CGVector? { nil }
}

@MainActor private final class Reported<Value> {
    var last: Value?
    var phase = ScrollPhase.idle
    weak var spot: ScrollSpot?
    weak var rules: ScrollRules?

    func geometry(in tree: ViewTree) -> ScrollGeometry {
        rules?.spot.flatMap { Windows.of(tree).box($0) }.map { ScrollGeometry($0) }
            ?? ScrollGeometry(contentOffset: .zero, contentSize: .zero, contentInsets: EdgeInsets(), containerSize: .zero)
    }
}

extension View {
    private func reporting<Value>(
        _ type: Value.Type, _ change: @escaping (Reported<Value>, ViewTree) -> Void, _ report: @escaping (Reported<Value>, ViewTree) -> Report
    ) -> Group {
        let group = group
        return Group { tree in
            tree.keep({ $0 ?? Reported<Value>() }) { (reported: Reported<Value>) in
                tree.report {
                    tree.render(group.ruled({ rules, tree in
                        reported.rules = rules
                        change(reported, tree)
                    }))
                } as: { report(reported, tree) }
            }
        }
    }

    /// Goes where the app sends it, and tells the app that a person scrolled away, with the view in sight if a target layout names it.
    public func scrollPosition(_ position: Binding<ScrollPosition>, anchor: UnitPoint? = nil) -> some View {
        ruled({ rules, tree in
            tree.namesCells = true
            rules.moved = {
                guard !position.wrappedValue.isPositionedByUser || position.wrappedValue.target != .none else { return }
                (position.wrappedValue.target, position.wrappedValue.isPositionedByUser) = (.none, true)
                rules.known = nil
            }
            rules.position = (anchor, { id in position.wrappedValue.target = .view(.init(id: id), nil) })
        }, after: { rules, tree in
            let value = position.wrappedValue
            guard let spot = rules.spot, !value.isPositionedByUser, rules.sent.map({ $0.turn != value.turn || $0.spot !== spot }) ?? true else { return }
            rules.sent = (value.turn, spot)
            let windows = Windows.of(tree)
            switch value.target {
            case .none: break
            case .edge(.top): windows.scroll(spot, to: (nil, 0))
            case .edge(.bottom): windows.scroll(spot, to: (nil, 1e9))
            case .edge(.leading): windows.scroll(spot, to: (0, nil))
            case .edge(.trailing): windows.scroll(spot, to: (1e9, nil))
            case .place(let x, let y): windows.scroll(spot, to: (x.map { Double($0) }, y.map { Double($0) }))
            case .view(let shown, let own): windows.scroll(spot, to: shown.id, anchor: own ?? anchor)
            }
        })
    }

    /// Runs when the view appears, and whenever the value changes.
    public func onScrollGeometryChange<Value: Equatable>(
        for type: Value.Type, of transform: @escaping (ScrollGeometry) -> Value, action: @escaping (_ oldValue: Value, _ newValue: Value) -> Void
    ) -> some View {
        reporting(type, { _, tree in tree.settles() }) { reported, tree in
            @MainActor func tell() {
                let new = transform(reported.geometry(in: tree)), old = reported.last
                reported.last = new
                action(old ?? new, new)
            }
            return Report(appear: { MainActor.assumeIsolated { tell() } }, update: { _ in
                MainActor.assumeIsolated { reported.last == transform(reported.geometry(in: tree)) } ? nil : { MainActor.assumeIsolated { tell() } }
            }, outerFirst: true, appearsInOrder: true)
        }
    }

    public func onScrollPhaseChange(_ action: @escaping (_ oldPhase: ScrollPhase, _ newPhase: ScrollPhase) -> Void) -> some View {
        onScrollPhaseChange { old, new, _ in action(old, new) }
    }
    /// As recorded, it also says that each new scroll view is idle.
    public func onScrollPhaseChange(_ action: @escaping (_ oldPhase: ScrollPhase, _ newPhase: ScrollPhase, _ context: ScrollPhaseChangeContext) -> Void) -> some View {
        reporting(Never.self, { reported, tree in
            reported.rules?.phased = { phase in
                let old = reported.phase
                reported.phase = phase
                action(old, phase, ScrollPhaseChangeContext(geometry: reported.geometry(in: tree)))
            }
        }) { reported, tree in
            @MainActor func tell() {
                reported.spot = reported.rules?.spot
                if reported.spot != nil { action(.idle, .idle, ScrollPhaseChangeContext(geometry: reported.geometry(in: tree))) }
            }
            return Report(appear: { MainActor.assumeIsolated { tell() } }, update: { _ in
                MainActor.assumeIsolated { reported.spot === reported.rules?.spot } ? nil : { MainActor.assumeIsolated { tell() } }
            }, outerFirst: true, appearsInOrder: true)
        }
    }

    /// As long as the scroll view around, or the screen if there is none.
    public func containerRelativeFrame(_ axes: Axis.Set, alignment: Alignment = .center) -> some View {
        containerRelativeFrame(axes, alignment: alignment) { length, _ in length }
    }
    /// As long as `span` of `count` views that fill it with this spacing.
    public func containerRelativeFrame(_ axes: Axis.Set, count: Int, span: Int = 1, spacing: CGFloat, alignment: Alignment = .center) -> some View {
        containerRelativeFrame(axes, alignment: alignment) { length, _ in
            let one = (length - spacing * CGFloat(count - 1)) / CGFloat(max(1, count))
            return max(0, one * CGFloat(span) + spacing * CGFloat(span - 1))
        }
    }
    public func containerRelativeFrame(_ axes: Axis.Set, alignment: Alignment = .center, _ length: @escaping (CGFloat, Axis) -> CGFloat) -> some View {
        let group = group
        return Group { tree in
            tree.located { spot in
                let room = spot.container
                return tree.render(group).map { node in
                    var node = node
                    node.order(.frame(
                        axes.contains(.horizontal) ? Double(length(CGFloat(room.width), .horizontal)) : nil,
                        axes.contains(.vertical) ? Double(length(CGFloat(room.height), .vertical)) : nil, alignment))
                    return node
                }
            }
        }
    }
}
