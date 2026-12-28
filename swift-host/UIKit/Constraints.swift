@_spi(Resources) import SwiftUI

public struct UILayoutPriority: RawRepresentable, Hashable, Comparable, Sendable {
    public let rawValue: Float
    public init(rawValue: Float) { self.rawValue = rawValue }
    public init(_ rawValue: Float) { self.rawValue = rawValue }
    public static let required = Self(1000), defaultHigh = Self(750), defaultLow = Self(250), fittingSizeLevel = Self(50)
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

@preconcurrency @MainActor open class NSLayoutConstraint: NSObject {
    public enum Axis: Int, Sendable { case horizontal, vertical }
    public enum Relation: Int, Sendable { case lessThanOrEqual = -1, equal, greaterThanOrEqual }
    enum Edge { case left, right, top, bottom, centerX, centerY, width, height, baseline }

    /// One side of a constraint.
    struct Side {
        weak var view: UIView?
        let edge: Edge
    }

    let first: Side
    let second: Side?
    public let relation: Relation
    public let multiplier: CGFloat
    open var constant: CGFloat { didSet { first.view?.changed() } }
    open var priority = UILayoutPriority.required
    open var identifier: String?
    open var isActive = false {
        didSet {
            guard isActive != oldValue, let view = first.view else { return }
            if isActive { view.constraints.append(self) } else { view.constraints.removeAll { $0 === self } }
            view.changed()
        }
    }

    init(_ first: Side, _ relation: Relation, _ second: Side?, multiplier: CGFloat = 1, constant: CGFloat) {
        (self.first, self.relation, self.second, self.multiplier, self.constant) = (first, relation, second, multiplier, constant)
    }

    open class func activate(_ constraints: [NSLayoutConstraint]) { for constraint in constraints { constraint.isActive = true } }
    open class func deactivate(_ constraints: [NSLayoutConstraint]) { for constraint in constraints { constraint.isActive = false } }
}

@preconcurrency @MainActor open class NSLayoutAnchor<Kind: AnyObject>: NSObject {
    let side: NSLayoutConstraint.Side
    init(_ view: UIView?, _ edge: NSLayoutConstraint.Edge) { side = NSLayoutConstraint.Side(view: view, edge: edge) }

    public func constraint(equalTo anchor: NSLayoutAnchor<Kind>, constant: CGFloat = 0) -> NSLayoutConstraint {
        NSLayoutConstraint(side, .equal, anchor.side, constant: constant)
    }
    public func constraint(greaterThanOrEqualTo anchor: NSLayoutAnchor<Kind>, constant: CGFloat = 0) -> NSLayoutConstraint {
        NSLayoutConstraint(side, .greaterThanOrEqual, anchor.side, constant: constant)
    }
    public func constraint(lessThanOrEqualTo anchor: NSLayoutAnchor<Kind>, constant: CGFloat = 0) -> NSLayoutConstraint {
        NSLayoutConstraint(side, .lessThanOrEqual, anchor.side, constant: constant)
    }
}

public final class NSLayoutXAxisAnchor: NSLayoutAnchor<NSLayoutXAxisAnchor> {}
public final class NSLayoutYAxisAnchor: NSLayoutAnchor<NSLayoutYAxisAnchor> {}
public final class NSLayoutDimension: NSLayoutAnchor<NSLayoutDimension> {
    public func constraint(equalToConstant constant: CGFloat) -> NSLayoutConstraint { NSLayoutConstraint(side, .equal, nil, constant: constant) }
    public func constraint(greaterThanOrEqualToConstant constant: CGFloat) -> NSLayoutConstraint {
        NSLayoutConstraint(side, .greaterThanOrEqual, nil, constant: constant)
    }
    public func constraint(lessThanOrEqualToConstant constant: CGFloat) -> NSLayoutConstraint {
        NSLayoutConstraint(side, .lessThanOrEqual, nil, constant: constant)
    }
    public func constraint(equalTo anchor: NSLayoutDimension, multiplier: CGFloat, constant: CGFloat = 0) -> NSLayoutConstraint {
        NSLayoutConstraint(side, .equal, anchor.side, multiplier: multiplier, constant: constant)
    }
}

/// The part of a view inside its safe area. SwiftUI already keeps the view inside the screen's, so this is all of it.
@preconcurrency @MainActor open class UILayoutGuide: NSObject {
    private weak var view: UIView?
    init(_ view: UIView) { self.view = view }
    public var leadingAnchor: NSLayoutXAxisAnchor { NSLayoutXAxisAnchor(view, .left) }
    public var trailingAnchor: NSLayoutXAxisAnchor { NSLayoutXAxisAnchor(view, .right) }
    public var leftAnchor: NSLayoutXAxisAnchor { NSLayoutXAxisAnchor(view, .left) }
    public var rightAnchor: NSLayoutXAxisAnchor { NSLayoutXAxisAnchor(view, .right) }
    public var topAnchor: NSLayoutYAxisAnchor { NSLayoutYAxisAnchor(view, .top) }
    public var bottomAnchor: NSLayoutYAxisAnchor { NSLayoutYAxisAnchor(view, .bottom) }
    public var centerXAnchor: NSLayoutXAxisAnchor { NSLayoutXAxisAnchor(view, .centerX) }
    public var centerYAnchor: NSLayoutYAxisAnchor { NSLayoutYAxisAnchor(view, .centerY) }
    public var widthAnchor: NSLayoutDimension { NSLayoutDimension(view, .width) }
    public var heightAnchor: NSLayoutDimension { NSLayoutDimension(view, .height) }
}

extension UIView {
    public var safeAreaLayoutGuide: UILayoutGuide { UILayoutGuide(self) }
    public var leadingAnchor: NSLayoutXAxisAnchor { NSLayoutXAxisAnchor(self, .left) }
    public var trailingAnchor: NSLayoutXAxisAnchor { NSLayoutXAxisAnchor(self, .right) }
    public var leftAnchor: NSLayoutXAxisAnchor { NSLayoutXAxisAnchor(self, .left) }
    public var rightAnchor: NSLayoutXAxisAnchor { NSLayoutXAxisAnchor(self, .right) }
    public var topAnchor: NSLayoutYAxisAnchor { NSLayoutYAxisAnchor(self, .top) }
    public var bottomAnchor: NSLayoutYAxisAnchor { NSLayoutYAxisAnchor(self, .bottom) }
    public var centerXAnchor: NSLayoutXAxisAnchor { NSLayoutXAxisAnchor(self, .centerX) }
    public var centerYAnchor: NSLayoutYAxisAnchor { NSLayoutYAxisAnchor(self, .centerY) }
    public var firstBaselineAnchor: NSLayoutYAxisAnchor { NSLayoutYAxisAnchor(self, .baseline) }
    public var widthAnchor: NSLayoutDimension { NSLayoutDimension(self, .width) }
    public var heightAnchor: NSLayoutDimension { NSLayoutDimension(self, .height) }

    public func addConstraints(_ constraints: [NSLayoutConstraint]) { NSLayoutConstraint.activate(constraints) }
    public func addConstraint(_ constraint: NSLayoutConstraint) { constraint.isActive = true }
    public func removeConstraints(_ constraints: [NSLayoutConstraint]) { NSLayoutConstraint.deactivate(constraints) }

    /// Follows the constraints that tie a view to its superview or give it a size. There is no solver for the others.
    func constrained(in parent: UIView) -> Group {
        var at: [NSLayoutConstraint.Edge: Double] = [:]
        for constraint in constraints + parent.constraints.filter({ $0.second?.view === self }) {
            let isFlipped = constraint.first.view !== self
            let own = isFlipped ? constraint.second!.edge : constraint.first.edge
            let other = isFlipped ? constraint.first : constraint.second
            let constant = Double(isFlipped ? -constraint.constant : constraint.constant)
            let isSize = own == .width || own == .height
            if constraint.relation == .equal, other == nil {
                at[own] = constant
            } else if constraint.relation == .equal, constraint.multiplier == 1, let other, other.view === parent, other.edge == own, !isSize || constant == 0 {
                at[own] = isSize ? .infinity : constant
            } else {
                SideEffects.reached("NSLayoutConstraint in \(type(of: parent))", "only fixed sizes and ties to the same edge of the superview are followed")
            }
        }
        let across = at[.left] != nil && at[.right] != nil || at[.width] == .infinity
        let down = at[.top] != nil && at[.bottom] != nil || at[.height] == .infinity
        var shown = drawn(fills: (across || at[.width] != nil, down || at[.height] != nil))
        shown = Group(any: shown.frame(width: across ? nil : at[.width], height: down ? nil : at[.height]))
        shown = Group(any: shown.padding(.leading, at[.left] ?? 0).padding(.trailing, -(at[.right] ?? 0))
            .padding(.top, at[.top] ?? 0).padding(.bottom, -(at[.bottom] ?? 0)))
        shown = Group(any: shown.offset(x: at[.centerX] ?? 0, y: at[.centerY] ?? 0))
        let horizontal: HorizontalAlignment = across || at[.centerX] != nil ? .center : at[.right] != nil ? .trailing : .leading
        let vertical: VerticalAlignment = down || at[.centerY] != nil ? .center : at[.bottom] != nil ? .bottom : .top
        return Group(any: shown.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Alignment(horizontal: horizontal, vertical: vertical)))
    }

    /// The width and height that constraints fix.
    var fixedSize: (width: Double?, height: Double?) {
        func size(_ edge: NSLayoutConstraint.Edge) -> Double? {
            constraints.last { $0.first.edge == edge && $0.second == nil && $0.relation == .equal }.map { Double($0.constant) }
        }
        return (size(.width), size(.height))
    }
}
