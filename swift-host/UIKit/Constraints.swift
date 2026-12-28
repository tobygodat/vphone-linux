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
    public enum Attribute: Int, Sendable {
        case notAnAttribute = 0, left, right, top, bottom, leading, trailing, width, height, centerX, centerY, lastBaseline, firstBaseline
        case leftMargin, rightMargin, topMargin, bottomMargin, leadingMargin, trailingMargin, centerXWithinMargins, centerYWithinMargins
    }
    enum Edge {
        case left, right, top, bottom, centerX, centerY, width, height, baseline, other

        /// The host reads from left to right.
        init(_ attribute: Attribute) {
            self = switch attribute {
            case .left, .leading: .left
            case .right, .trailing: .right
            case .top: .top
            case .bottom: .bottom
            case .width: .width
            case .height: .height
            case .centerX: .centerX
            case .centerY: .centerY
            case .firstBaseline, .lastBaseline: .baseline
            default: .other
            }
        }
        var attribute: Attribute {
            switch self {
            case .left: .leading
            case .right: .trailing
            case .top: .top
            case .bottom: .bottom
            case .width: .width
            case .height: .height
            case .centerX: .centerX
            case .centerY: .centerY
            case .baseline: .firstBaseline
            case .other: .notAnAttribute
            }
        }
    }

    /// One side of a constraint.
    struct Side {
        weak var view: UIView?
        let edge: Edge
    }

    let first: Side
    let second: Side?
    public let firstAttribute: Attribute, secondAttribute: Attribute
    public var firstItem: AnyObject? { first.view }
    public var secondItem: AnyObject? { second?.view }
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

    /// Each item is a view or a layout guide.
    public init(item: Any, attribute: Attribute, relatedBy relation: Relation, toItem other: Any?, attribute otherAttribute: Attribute,
                multiplier: CGFloat, constant: CGFloat) {
        func view(_ item: Any?) -> UIView? { item as? UIView ?? (item as? UILayoutGuide)?.owningView }
        first = Side(view: view(item), edge: Edge(attribute))
        second = view(other).map { Side(view: $0, edge: Edge(otherAttribute)) }
        (firstAttribute, secondAttribute) = (attribute, second == nil ? .notAnAttribute : otherAttribute)
        (self.relation, self.multiplier, self.constant) = (relation, multiplier, constant)
    }
    convenience init(_ first: Side, _ relation: Relation, _ second: Side?, multiplier: CGFloat = 1, constant: CGFloat) {
        self.init(item: first.view as Any, attribute: first.edge.attribute, relatedBy: relation,
                  toItem: second?.view, attribute: second?.edge.attribute ?? .notAnAttribute, multiplier: multiplier, constant: constant)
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
    public func constraint(greaterThanOrEqualTo anchor: NSLayoutDimension, multiplier: CGFloat, constant: CGFloat = 0) -> NSLayoutConstraint {
        NSLayoutConstraint(side, .greaterThanOrEqual, anchor.side, multiplier: multiplier, constant: constant)
    }
    public func constraint(lessThanOrEqualTo anchor: NSLayoutDimension, multiplier: CGFloat, constant: CGFloat = 0) -> NSLayoutConstraint {
        NSLayoutConstraint(side, .lessThanOrEqual, anchor.side, multiplier: multiplier, constant: constant)
    }
}

/// The part of a view inside its safe area. SwiftUI already keeps the view inside the screen's, so this is all of it.
@preconcurrency @MainActor open class UILayoutGuide: NSObject {
    private weak var view: UIView?
    init(_ view: UIView) { self.view = view }
    public var owningView: UIView? { view }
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
}
