@_spi(Resources) import SwiftUI

/// The views below exist for what an app sets through `appearance()`. An app can't make one, because the host has no such
/// view to show.
@MainActor private func ignore(_ setting: String) { SideEffects.ignore(setting) }

open class UINavigationBar: UIView {
    private static let proxy = UINavigationBar(())
    public static func appearance() -> UINavigationBar { proxy }
    init(_: Void) { super.init(frame: .zero) }
    public required init?(coder: NSCoder) { nil }

    open var standardAppearance = UINavigationBarAppearance() { didSet { standardAppearance = standardAppearance.copied(); said("standardAppearance") } }
    open var compactAppearance: UINavigationBarAppearance? { didSet { compactAppearance = compactAppearance?.copied(); said("compactAppearance") } }
    open var scrollEdgeAppearance: UINavigationBarAppearance? { didSet { scrollEdgeAppearance = scrollEdgeAppearance?.copied(); said("scrollEdgeAppearance") } }
    open var compactScrollEdgeAppearance: UINavigationBarAppearance? {
        didSet { compactScrollEdgeAppearance = compactScrollEdgeAppearance?.copied(); said("compactScrollEdgeAppearance") }
    }
    open var titleTextAttributes: [NSAttributedString.Key: Any]? { didSet { said("titleTextAttributes") } }
    open var largeTitleTextAttributes: [NSAttributedString.Key: Any]? { didSet { said("largeTitleTextAttributes") } }
    open var barTintColor: UIColor? { didSet { said("barTintColor") } }
    open var isTranslucent = true { didSet { said("isTranslucent") } }
    open var prefersLargeTitles = false { didSet { said("prefersLargeTitles") } }
    open var shadowImage: UIImage? { didSet { said("shadowImage") } }
    open var backIndicatorImage: UIImage? { didSet { said("backIndicatorImage") } }
    open var backIndicatorTransitionMaskImage: UIImage? { didSet { said("backIndicatorTransitionMaskImage") } }
    open override var tintColor: UIColor! { didSet { said("tintColor") } }
    open override var backgroundColor: UIColor? { didSet { said("backgroundColor") } }
    open func setBackgroundImage(_ image: UIImage?, for metrics: UIBarMetrics) { said("setBackgroundImage") }

    private func said(_ setting: String) { ignore("UINavigationBar.appearance().\(setting)") }
}
public enum UIBarMetrics: Int, Sendable { case `default`, compact, defaultPrompt = 101, compactPrompt }

open class UITabBar: UIView {
    private static let proxy = UITabBar(())
    public static func appearance() -> UITabBar { proxy }
    init(_: Void) { super.init(frame: .zero) }
    public required init?(coder: NSCoder) { nil }

    open var standardAppearance = UITabBarAppearance() { didSet { standardAppearance = standardAppearance.copied(); said("standardAppearance") } }
    open var scrollEdgeAppearance: UITabBarAppearance? { didSet { scrollEdgeAppearance = scrollEdgeAppearance?.copied(); said("scrollEdgeAppearance") } }
    open var barTintColor: UIColor? { didSet { said("barTintColor") } }
    open var unselectedItemTintColor: UIColor? { didSet { said("unselectedItemTintColor") } }
    open var isTranslucent = true { didSet { said("isTranslucent") } }
    open var shadowImage: UIImage? { didSet { said("shadowImage") } }
    open var backgroundImage: UIImage? { didSet { said("backgroundImage") } }
    open override var tintColor: UIColor! { didSet { said("tintColor") } }
    open override var backgroundColor: UIColor? { didSet { said("backgroundColor") } }
    open override var isHidden: Bool { didSet { said("isHidden") } }

    private func said(_ setting: String) { ignore("UITabBar.appearance().\(setting)") }
}

open class UITableView: UIScrollView {
    private static let proxy = UITableView(())
    public static func appearance() -> UITableView { proxy }
    init(_: Void) { super.init(frame: .zero) }
    public required init?(coder: NSCoder) { nil }

    open var separatorStyle = UITableViewCell.SeparatorStyle.singleLine { didSet { said("separatorStyle") } }
    open var separatorColor: UIColor? { didSet { said("separatorColor") } }
    open var separatorInset = UIEdgeInsets(top: 0, left: 15, bottom: 0, right: 0) { didSet { said("separatorInset") } }
    open var tableHeaderView: UIView? { didSet { said("tableHeaderView") } }
    open var tableFooterView: UIView? { didSet { said("tableFooterView") } }
    open var backgroundView: UIView? { didSet { said("backgroundView") } }
    open var sectionHeaderTopPadding: CGFloat = 0 { didSet { said("sectionHeaderTopPadding") } }
    open var allowsSelection = true { didSet { said("allowsSelection") } }
    open override var tintColor: UIColor! { didSet { said("tintColor") } }
    open override var backgroundColor: UIColor? { didSet { said("backgroundColor") } }
    open override var isScrollEnabled: Bool { didSet { said("isScrollEnabled") } }
    open override var bounces: Bool { didSet { said("bounces") } }
    open override var contentInset: UIEdgeInsets { didSet { said("contentInset") } }
    open override var keyboardDismissMode: KeyboardDismissMode { didSet { said("keyboardDismissMode") } }
    open override var showsVerticalScrollIndicator: Bool { didSet { said("showsVerticalScrollIndicator") } }

    private func said(_ setting: String) { ignore("UITableView.appearance().\(setting)") }
}

open class UITableViewCell: UIView {
    public enum SeparatorStyle: Int, Sendable { case none, singleLine }
    public enum SelectionStyle: Int, Sendable { case none, blue, gray, `default` }
    private static let proxy = UITableViewCell(())
    public static func appearance() -> UITableViewCell { proxy }
    init(_: Void) { super.init(frame: .zero) }
    public required init?(coder: NSCoder) { nil }

    open var selectionStyle = SelectionStyle.default { didSet { said("selectionStyle") } }
    open var selectedBackgroundView: UIView? { didSet { said("selectedBackgroundView") } }
    open override var tintColor: UIColor! { didSet { said("tintColor") } }
    open override var backgroundColor: UIColor? { didSet { said("backgroundColor") } }

    private func said(_ setting: String) { ignore("UITableViewCell.appearance().\(setting)") }
}

open class UISwitch: UIControl {
    private static let proxy = UISwitch(())
    public static func appearance() -> UISwitch { proxy }
    init(_: Void) { super.init(frame: .zero) }
    public required init?(coder: NSCoder) { nil }

    open var onTintColor: UIColor? { didSet { said("onTintColor") } }
    open var thumbTintColor: UIColor? { didSet { said("thumbTintColor") } }
    open override var tintColor: UIColor! { didSet { said("tintColor") } }

    private func said(_ setting: String) { ignore("UISwitch.appearance().\(setting)") }
}

private final class FieldProxy: UITextField {
    static let shared = FieldProxy()
    override var tintColor: UIColor! { didSet { said("tintColor") } }
    override var backgroundColor: UIColor? { didSet { said("backgroundColor") } }
    override var textColor: UIColor? { didSet { said("textColor") } }
    override var font: UIFont? { didSet { said("font") } }
    override var keyboardType: UIKeyboardType { didSet { said("keyboardType") } }
    override var clearButtonMode: ViewMode { didSet { said("clearButtonMode") } }
    private func said(_ setting: String) { ignore("UITextField.appearance().\(setting)") }
}
extension UITextField {
    public static func appearance() -> UITextField { FieldProxy.shared }
}
