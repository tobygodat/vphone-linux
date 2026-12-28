extension NSAttributedString.Key {
    public static let font = Self(rawValue: "NSFont"), foregroundColor = Self(rawValue: "NSColor"), backgroundColor = Self(rawValue: "NSBackgroundColor")
    public static let kern = Self(rawValue: "NSKern"), underlineStyle = Self(rawValue: "NSUnderline"), strikethroughStyle = Self(rawValue: "NSStrikethrough")
}

public struct UIOffset: Hashable, Sendable {
    public var horizontal: CGFloat, vertical: CGFloat
    public init(horizontal: CGFloat = 0, vertical: CGFloat = 0) { (self.horizontal, self.vertical) = (horizontal, vertical) }
    public static let zero = Self()
}

/// How a bar looks. A bar keeps a copy, so a later change to the original does not reach it.
@preconcurrency @MainActor open class UIBarAppearance: NSObject {
    enum Background { case standard, opaque, transparent }
    private(set) var background = Background.standard
    open var backgroundColor: UIColor?
    open var backgroundEffect: UIBlurEffect?
    open var backgroundImage: UIImage?
    open var shadowColor: UIColor?
    open var shadowImage: UIImage?

    public required override init() { super.init() }
    public convenience init(barAppearance: UIBarAppearance) {
        self.init()
        take(barAppearance)
    }

    open func configureWithDefaultBackground() { configure(.standard) }
    open func configureWithOpaqueBackground() { configure(.opaque) }
    open func configureWithTransparentBackground() { configure(.transparent) }
    private func configure(_ new: Background) {
        background = new
        (backgroundColor, backgroundEffect, backgroundImage, shadowColor, shadowImage) = (nil, nil, nil, nil, nil)
    }

    func take(_ other: UIBarAppearance) {
        (background, backgroundColor, backgroundEffect) = (other.background, other.backgroundColor, other.backgroundEffect)
        (backgroundImage, shadowColor, shadowImage) = (other.backgroundImage, other.shadowColor, other.shadowImage)
    }
    final func copied() -> Self {
        let new = Self()
        new.take(self)
        return new
    }
}

@preconcurrency @MainActor public final class UIBarButtonItemStateAppearance: NSObject {
    public var titleTextAttributes: [NSAttributedString.Key: Any] = [:]
    public var titlePositionAdjustment = UIOffset.zero
    public var backgroundImage: UIImage?
}
@preconcurrency @MainActor public final class UIBarButtonItemAppearance: NSObject {
    public enum Style: Int, Sendable { case plain, done = 2 }
    public let normal = UIBarButtonItemStateAppearance(), highlighted = UIBarButtonItemStateAppearance()
    public let disabled = UIBarButtonItemStateAppearance(), focused = UIBarButtonItemStateAppearance()
    public override init() { super.init() }
    public convenience init(style: Style) { self.init() }
}

open class UINavigationBarAppearance: UIBarAppearance {
    open var titleTextAttributes: [NSAttributedString.Key: Any] = [:]
    open var largeTitleTextAttributes: [NSAttributedString.Key: Any] = [:]
    open var titlePositionAdjustment = UIOffset.zero
    open var buttonAppearance = UIBarButtonItemAppearance()
    open var backButtonAppearance = UIBarButtonItemAppearance()
    open var doneButtonAppearance = UIBarButtonItemAppearance()

    override func take(_ other: UIBarAppearance) {
        super.take(other)
        guard let other = other as? UINavigationBarAppearance else { return }
        (titleTextAttributes, largeTitleTextAttributes) = (other.titleTextAttributes, other.largeTitleTextAttributes)
        titlePositionAdjustment = other.titlePositionAdjustment
        (buttonAppearance, backButtonAppearance, doneButtonAppearance) = (other.buttonAppearance, other.backButtonAppearance, other.doneButtonAppearance)
    }
}

open class UIToolbarAppearance: UIBarAppearance {
    open var buttonAppearance = UIBarButtonItemAppearance()
    open var doneButtonAppearance = UIBarButtonItemAppearance()
    override func take(_ other: UIBarAppearance) {
        super.take(other)
        guard let other = other as? UIToolbarAppearance else { return }
        (buttonAppearance, doneButtonAppearance) = (other.buttonAppearance, other.doneButtonAppearance)
    }
}

@preconcurrency @MainActor public final class UITabBarItemStateAppearance: NSObject {
    public var iconColor: UIColor?
    public var titleTextAttributes: [NSAttributedString.Key: Any] = [:]
    public var titlePositionAdjustment = UIOffset.zero
    public var badgeBackgroundColor: UIColor?
    public var badgeTextAttributes: [NSAttributedString.Key: Any] = [:]
}
@preconcurrency @MainActor public final class UITabBarItemAppearance: NSObject {
    public enum Style: Int, Sendable { case stacked, inline, compactInline }
    public let normal = UITabBarItemStateAppearance(), selected = UITabBarItemStateAppearance()
    public let disabled = UITabBarItemStateAppearance(), focused = UITabBarItemStateAppearance()
    public override init() { super.init() }
    public convenience init(style: Style) { self.init() }
}
open class UITabBarAppearance: UIBarAppearance {
    open var stackedLayoutAppearance = UITabBarItemAppearance()
    open var inlineLayoutAppearance = UITabBarItemAppearance()
    open var compactInlineLayoutAppearance = UITabBarItemAppearance()
    open var selectionIndicatorTintColor: UIColor?

    override func take(_ other: UIBarAppearance) {
        super.take(other)
        guard let other = other as? UITabBarAppearance else { return }
        (stackedLayoutAppearance, inlineLayoutAppearance) = (other.stackedLayoutAppearance, other.inlineLayoutAppearance)
        (compactInlineLayoutAppearance, selectionIndicatorTintColor) = (other.compactInlineLayoutAppearance, other.selectionIndicatorTintColor)
    }
}
