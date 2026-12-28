@_spi(Resources) import SwiftUI

/// Gives every view inside a hosted one its frame once SwiftUI has chosen the size of the outermost view, as UIKit does before
/// it draws. Only then do the views' own layouts run, with the sizes they really have.
@MainActor final class Arranging {
    /// The outermost view whose layout runs. What changes in it meanwhile is drawn right after, or at the end asks for another build.
    static var root: UIView?
    static var isStale = false

    private let root: UIView
    private var pieces: [ObjectIdentifier: Sizes.Piece] = [:]

    init(_ root: UIView, _ sizes: Sizes) {
        self.root = root
        func measure(_ view: UIView) {
            for view in view.subviews {
                if let content = view.content { pieces[ObjectIdentifier(view)] = sizes.piece(content) }
                measure(view)
            }
        }
        measure(root)
    }

    func run(_ size: CGSize) {
        let before = (Self.root, Self.isStale)
        (Self.root, Self.isStale) = (root, false)
        if root.frame.size != size { root.frame.size = size }
        // A layout may change constraints or the size of a view that has a layout of its own.
        for _ in 0..<10 {
            if root.hasConstrainedViews { solve() }
            guard root.layOut() else { break }
        }
        let isStale = Self.isStale
        (Self.root, Self.isStale) = before
        if isStale { root.changed() }
    }

    func content(of view: UIView) -> Group? { pieces[ObjectIdentifier(view)]?.view }

    /// Whether the view is as wide as its own text or picture on one line.
    func hasOwnWidth(_ view: UIView) -> Bool {
        guard view.hasOwnSize.width, let width = natural(view).width else { return false }
        return abs(width - Double(view.frame.width)) < 0.34
    }

    /// The size that the view likes best along each axis, or nil if any will do. A width makes a text wrap.
    private func natural(_ view: UIView, width: Double? = nil) -> (width: Double?, height: Double?) {
        let (own, intrinsic) = (view.hasOwnSize, view.intrinsicContentSize)
        let measured = own.width || own.height ? pieces[ObjectIdentifier(view)]?.size(width: width) : nil
        func pick(_ own: Bool, _ measured: CGFloat?, _ intrinsic: CGFloat) -> Double? {
            own ? measured.map { Double($0) } : intrinsic < 0 ? nil : Double(intrinsic)
        }
        return (pick(own.width, measured?.width, intrinsic.width), pick(own.height, measured?.height, intrinsic.height))
    }

    /// Finds the frames that constraints and stack views ask for. A text's height depends on its width, so a second round
    /// follows once the widths are known.
    private func solve() {
        var widths: [ObjectIdentifier: Double] = [:]
        for _ in 0..<2 {
            let system = ConstraintSystem(root) { [self] in natural($0, width: widths[ObjectIdentifier($0)]) }
            let isDone = system.apply { view, width in
                guard view.hasOwnSize.height, abs((widths[ObjectIdentifier(view)] ?? -1) - width) > 0.01 else { return }
                widths[ObjectIdentifier(view)] = width
            }
            if isDone { return }
        }
    }
}

/// Lengths and places as sums of unknown numbers.
private struct Sum {
    var parts: [Int: Double] = [:]
    var constant = 0.0

    static func + (a: Sum, b: Sum) -> Sum { a.adding(b, times: 1) }
    static func - (a: Sum, b: Sum) -> Sum { a.adding(b, times: -1) }
    static func + (a: Sum, b: Double) -> Sum { Sum(parts: a.parts, constant: a.constant + b) }
    static func * (a: Sum, b: Double) -> Sum { Sum(parts: a.parts.mapValues { $0 * b }, constant: a.constant * b) }

    func adding(_ other: Sum, times factor: Double) -> Sum {
        var result = self
        result.constant += other.constant * factor
        for (index, part) in other.parts {
            let sum = (result.parts[index] ?? 0) + part * factor
            result.parts[index] = abs(sum) < 1e-9 ? nil : sum
        }
        return result
    }
    func value(_ values: [Double]) -> Double { parts.reduce(constant) { $0 + $1.value * values[$1.key] } }
}

/// The constraints of all views in a hosted one, as sums that should be zero, or at least zero.
@MainActor private final class ConstraintSystem {
    private struct Box { var x, y, width, height: Sum }
    private struct Wish { let sum: Sum, isLimit: Bool, priority: Float }

    private let root: UIView
    private let natural: (UIView) -> (width: Double?, height: Double?)
    private var boxes: [ObjectIdentifier: Box] = [:]
    private var placed: [UIView] = []
    private var wishes: [Wish] = []
    private var count = 0

    init(_ root: UIView, natural: @escaping (UIView) -> (width: Double?, height: Double?)) {
        (self.root, self.natural) = (root, natural)
        boxes[ObjectIdentifier(root)] = Box(x: Sum(), y: Sum(), width: Sum(constant: Double(root.bounds.width)), height: Sum(constant: Double(root.bounds.height)))
        var all = [root]
        collect(root, into: &all)
        for view in all {
            for constraint in view.constraints { follow(constraint) }
            if let stack = view as? UIStackView { arrange(stack) }
        }
        for view in placed { settle(view) }
    }

    private func unknown() -> Sum {
        count += 1
        return Sum(parts: [count - 1: 1])
    }
    private func wish(_ sum: Sum, _ priority: Float = 1000, atLeast isLimit: Bool = false) { wishes.append(Wish(sum: sum, isLimit: isLimit, priority: priority)) }

    private func collect(_ parent: UIView, into all: inout [UIView]) {
        let around = boxes[ObjectIdentifier(parent)]!
        for view in parent.subviews {
            if view.isPlacedByConstraints {
                boxes[ObjectIdentifier(view)] = Box(x: unknown(), y: unknown(), width: unknown(), height: unknown())
                placed.append(view)
            } else {
                boxes[ObjectIdentifier(view)] = Box(x: around.x + Double(view.frame.minX), y: around.y + Double(view.frame.minY),
                                                    width: Sum(constant: Double(view.frame.width)), height: Sum(constant: Double(view.frame.height)))
            }
            all.append(view)
            collect(view, into: &all)
        }
    }

    private func place(_ edge: NSLayoutConstraint.Edge, of view: UIView) -> Sum? {
        guard let box = boxes[ObjectIdentifier(view)] else { return nil }
        switch edge {
        case .left: return box.x
        case .right: return box.x + box.width
        case .top: return box.y
        case .bottom: return box.y + box.height
        case .centerX: return box.x + box.width * 0.5
        case .centerY: return box.y + box.height * 0.5
        case .width: return box.width
        case .height: return box.height
        case .other: return nil
        case .baseline:
            // A label centers its text. Any other view rests on its lower edge.
            guard let label = view as? UILabel, let height = natural(label).height else { return box.y + box.height }
            return box.y + box.height * 0.5 + (Double(label.font.ascender) - height / 2)
        }
    }

    private func follow(_ constraint: NSLayoutConstraint) {
        guard let view = constraint.first.view else { return }
        if constraint.first.edge == .other || constraint.second?.edge == .other {
            return SideEffects.reached("NSLayoutConstraint in \(type(of: view))", "a constraint to a view's margins is not followed")
        }
        guard let first = place(constraint.first.edge, of: view) else { return }
        var target = Sum(constant: Double(constraint.constant))
        if let second = constraint.second {
            guard let other = second.view, let sum = place(second.edge, of: other) else {
                SideEffects.reached("NSLayoutConstraint in \(type(of: view))", "a constraint to a view outside this one is not followed")
                return
            }
            target = target.adding(sum, times: Double(constraint.multiplier))
        }
        switch constraint.relation {
        case .equal: wish(first - target, constraint.priority.rawValue)
        case .greaterThanOrEqual: wish(first - target, constraint.priority.rawValue, atLeast: true)
        case .lessThanOrEqual: wish(target - first, constraint.priority.rawValue, atLeast: true)
        }
    }

    /// The constraints that a stack view makes for the views it arranges.
    private func arrange(_ stack: UIStackView) {
        let views = stack.shown, isRow = stack.axis == .horizontal
        guard let first = views.first, let last = views.last else { return }
        let (start, end, size): (NSLayoutConstraint.Edge, NSLayoutConstraint.Edge, NSLayoutConstraint.Edge) = isRow ? (.left, .right, .width) : (.top, .bottom, .height)
        let (low, high, center, depth): (NSLayoutConstraint.Edge, NSLayoutConstraint.Edge, NSLayoutConstraint.Edge, NSLayoutConstraint.Edge) =
            isRow ? (.top, .bottom, .centerY, .height) : (.left, .right, .centerX, .width)
        func at(_ edge: NSLayoutConstraint.Edge, _ view: UIView) -> Sum { place(edge, of: view)! }
        func long(_ view: UIView) -> Double? { isRow ? natural(view).width : natural(view).height }

        wish(at(start, first) - at(start, stack))
        wish(at(end, last) - at(end, stack))
        let spacing = Double(stack.spacing)
        let middle = isRow ? NSLayoutConstraint.Edge.centerX : .centerY
        let shared = views.count > 1 && (stack.distribution == .equalSpacing || stack.distribution == .equalCentering) ? unknown() : nil
        for (view, next) in zip(views, views.dropFirst()) {
            let gap = at(start, next) - at(end, view)
            if let shared {
                wish(stack.distribution == .equalSpacing ? gap - shared : at(middle, next) - at(middle, view) - shared)
                wish(gap + -spacing, atLeast: true)
                wish(gap + -spacing, 2)
            } else {
                wish(gap + -spacing)
            }
            switch stack.distribution {
            case .fillEqually: wish(at(size, next) - at(size, view))
            case .fillProportionally:
                if let a = long(view), let b = long(next), a > 0, b > 0 { wish(at(size, view) * (b / a) - at(size, next), 999) }
            default: wish(at(size, next) - at(size, view), 1)
            }
        }
        for view in views {
            switch stack.alignment {
            case .fill:
                wish(at(low, view) - at(low, stack))
                wish(at(high, view) - at(high, stack))
            case .leading: wish(at(low, view) - at(low, stack))
            case .trailing: wish(at(high, view) - at(high, stack))
            case .center: wish(at(center, view) - at(center, stack))
            case .firstBaseline, .lastBaseline:
                if isRow { wish(at(.baseline, view) - at(.baseline, first)) } else { wish(at(low, view) - at(low, stack)) }
            }
            wish(at(low, view) - at(low, stack), atLeast: true)
            wish(at(high, stack) - at(high, view), atLeast: true)
            // Without a depth from outside, the stack is as deep as its deepest view.
            wish(at(depth, stack) - at(depth, view), 3)
        }
    }

    /// The view's own size, against its priorities, and what is left over: no size, in the corner.
    private func settle(_ view: UIView) {
        let box = boxes[ObjectIdentifier(view)]!, own = natural(view)
        for (axis, size, own) in [(NSLayoutConstraint.Axis.horizontal, box.width, own.width), (.vertical, box.height, own.height)] {
            // No view gets a size below zero, whatever else is asked.
            wish(size, 2000, atLeast: true)
            if let own {
                wish(size + -own, view.contentHuggingPriority(for: axis).rawValue)
                wish(size + -own, view.contentCompressionResistancePriority(for: axis).rawValue, atLeast: true)
            }
            wish(size, 0.5)
        }
        let around = boxes[ObjectIdentifier(view.superview!)]!
        wish(box.x - around.x, 0.4)
        wish(box.y - around.y, 0.4)
    }

    /// The more important wishes come first, and one that contradicts them doesn't count. A limit counts once it is crossed.
    private func solved() -> [Double] {
        let wishes = wishes.enumerated().sorted { ($1.element.priority, $0.offset) < ($0.element.priority, $1.offset) }.map(\.element)
        var active: Set<Int> = []
        while true {
            var known: [Int: Sum] = [:]
            for (index, wish) in wishes.enumerated() where !wish.isLimit || active.contains(index) {
                var sum = Sum(constant: wish.sum.constant)
                for (index, part) in wish.sum.parts { sum = sum.adding(known[index] ?? Sum(parts: [index: 1]), times: part) }
                guard let (index, part) = sum.parts.max(by: { (abs($0.value), $1.key) < (abs($1.value), $0.key) }) else { continue }
                sum.parts[index] = nil
                let found = sum * (-1 / part)
                for (other, value) in known {
                    guard let part = value.parts[index] else { continue }
                    var value = value
                    value.parts[index] = nil
                    known[other] = value.adding(found, times: part)
                }
                known[index] = found
            }
            let values = (0..<count).map { known[$0]?.constant ?? 0 }
            guard let crossed = wishes.indices.first(where: { wishes[$0].isLimit && !active.contains($0) && wishes[$0].sum.value(values) < -0.01 }) else { return values }
            active.insert(crossed)
        }
    }

    /// Sets the frames, on whole pixels. Returns whether every text has the height for its width.
    func apply(_ tell: (UIView, Double) -> Void) -> Bool {
        let values = solved()
        var isDone = true
        func pixel(_ value: Double) -> CGFloat { CGFloat((value * 3).rounded() / 3) }
        for view in placed {
            let box = boxes[ObjectIdentifier(view)]!, around = boxes[ObjectIdentifier(view.superview!)]!
            let (width, height) = (box.width.value(values), box.height.value(values))
            let frame = CGRect(x: pixel(box.x.value(values) - around.x.value(values)), y: pixel(box.y.value(values) - around.y.value(values)),
                               width: pixel(max(width, 0)), height: pixel(max(height, 0)))
            if view.frame != frame { view.frame = frame }
            if let own = natural(view).width, view.hasOwnSize.height, width < own - 0.01 { isDone = false }
            tell(view, width)
        }
        return isDone
    }
}

/// The size an app gives for its view, asked with what SwiftUI offers.
struct AppSized: Layout {
    let size: @MainActor (ProposedViewSize) -> CGSize?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        MainActor.assumeIsolated { size(proposal) } ?? subviews[0].sizeThatFits(proposal)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
