@_spi(Resources) import SwiftUI

/// The views below exist for what an app sets through `appearance()`. An app can't make one, because the host has no such
/// view to show. What iOS was recorded to do with a setting in SwiftUI's bars happens here too, and the rest is listed as ignored.
@MainActor private func ignore(_ setting: String, asOnApple: Bool = false) {
    SideEffects.ignore(setting + (asOnApple ? " (iOS ignores it in SwiftUI too)" : ""))
}

@MainActor private func restyle() {
    let bar = UINavigationBar.appearance(), tabs = UITabBar.appearance()
    // The bar without content scrolled under it is the one that a check mostly sees.
    let edge = bar.scrollEdgeAppearance ?? bar.standardAppearance
    let tab = (tabs.scrollEdgeAppearance ?? tabs.standardAppearance).stackedLayoutAppearance.selected
    func title(_ own: [NSAttributedString.Key: Any], _ old: [NSAttributedString.Key: Any]?) -> BarStyles.Title {
        let own = own.isEmpty ? old ?? [:] : own
        return BarStyles.Title(color: (own[.foregroundColor] as? UIColor)?.drawn, font: (own[.font] as? UIFont).map { .system(size: $0.look.size, weight: $0.look.weight.swiftUI, design: $0.look.design) })
    }
    var styles = BarStyles()
    let own = bar.scrollEdgeAppearance.flatMap { $0.backgroundColor ?? ($0.background == .opaque ? .systemBackground : nil) }
    styles.background = (own ?? bar.backgroundColor ?? (bar.isTranslucent ? nil : .systemBackground))?.drawn
    styles.hidesLargeTitle = own != nil || bar.backgroundColor != nil
    styles.title = title(edge.titleTextAttributes, bar.titleTextAttributes)
    styles.largeTitle = title(edge.largeTitleTextAttributes, bar.largeTitleTextAttributes)
    styles.tabBackground = tabs.backgroundColor?.drawn
    styles.tabTint = (tab.iconColor ?? tab.titleTextAttributes[.foregroundColor] as? UIColor)?.drawn
    styles.use()
}

extension UIBarAppearance {
    /// The settings that the host doesn't show.
    fileprivate func unseen() -> [String] {
        [("backgroundEffect", backgroundEffect != nil), ("backgroundImage", backgroundImage != nil),
         ("shadowColor", shadowColor != nil), ("shadowImage", shadowImage != nil)].filter(\.1).map(\.0)
    }
}
private func unseen(_ attributes: [NSAttributedString.Key: Any], in name: String) -> [String] {
    attributes.keys.filter { $0 != .font && $0 != .foregroundColor }.map { "\(name)[\($0.rawValue)]" }.sorted()
}

open class UINavigationBar: UIView {
    private static let proxy = UINavigationBar(())
    public static func appearance() -> UINavigationBar { proxy }
    init(_: Void) { super.init(frame: .zero) }
    public required init?(coder: NSCoder) { nil }

    open var standardAppearance = UINavigationBarAppearance() {
        didSet {
            standardAppearance = standardAppearance.copied()
            took(standardAppearance, "standardAppearance")
            if standardAppearance.backgroundColor != nil, scrollEdgeAppearance == nil {
                said("standardAppearance.backgroundColor (iOS shows it only while content is scrolled under the bar)")
            }
        }
    }
    open var scrollEdgeAppearance: UINavigationBarAppearance? {
        didSet {
            scrollEdgeAppearance = scrollEdgeAppearance?.copied()
            took(scrollEdgeAppearance, "scrollEdgeAppearance")
        }
    }
    open var compactAppearance: UINavigationBarAppearance? { didSet { compactAppearance = compactAppearance?.copied(); said("compactAppearance") } }
    open var compactScrollEdgeAppearance: UINavigationBarAppearance? {
        didSet { compactScrollEdgeAppearance = compactScrollEdgeAppearance?.copied(); said("compactScrollEdgeAppearance") }
    }
    open var titleTextAttributes: [NSAttributedString.Key: Any]? { didSet { took(titleTextAttributes, "titleTextAttributes") } }
    open var largeTitleTextAttributes: [NSAttributedString.Key: Any]? { didSet { took(largeTitleTextAttributes, "largeTitleTextAttributes") } }
    open override var backgroundColor: UIColor? { didSet { restyle() } }
    open var barTintColor: UIColor? { didSet { said("barTintColor (iOS shows it only while content is scrolled under a bar that isn't translucent)") } }
    open override var tintColor: UIColor! { didSet { said("tintColor", asOnApple: true) } }
    open var isTranslucent = true { didSet { restyle() } }
    open var prefersLargeTitles = false { didSet { said("prefersLargeTitles") } }
    open var shadowImage: UIImage? { didSet { said("shadowImage") } }
    open var backIndicatorImage: UIImage? { didSet { said("backIndicatorImage") } }
    open var backIndicatorTransitionMaskImage: UIImage? { didSet { said("backIndicatorTransitionMaskImage") } }
    open func setBackgroundImage(_ image: UIImage?, for metrics: UIBarMetrics) { said("setBackgroundImage") }

    private func said(_ setting: String, asOnApple: Bool = false) { ignore("UINavigationBar.appearance().\(setting)", asOnApple: asOnApple) }
    private func took(_ attributes: [NSAttributedString.Key: Any]?, _ name: String) {
        for setting in unseen(attributes ?? [:], in: name) { said(setting) }
        restyle()
    }
    private func took(_ look: UINavigationBarAppearance?, _ name: String) {
        guard let look else { return restyle() }
        let titles = unseen(look.titleTextAttributes, in: "titleTextAttributes") + unseen(look.largeTitleTextAttributes, in: "largeTitleTextAttributes")
        for setting in look.unseen() + titles { said("\(name).\(setting)") }
        restyle()
    }
}
public enum UIBarMetrics: Int, Sendable { case `default`, compact, defaultPrompt = 101, compactPrompt }

open class UITabBar: UIView {
    private static let proxy = UITabBar(())
    public static func appearance() -> UITabBar { proxy }
    init(_: Void) { super.init(frame: .zero) }
    public required init?(coder: NSCoder) { nil }

    open var standardAppearance = UITabBarAppearance() {
        didSet {
            standardAppearance = standardAppearance.copied()
            took(standardAppearance, "standardAppearance")
        }
    }
    open var scrollEdgeAppearance: UITabBarAppearance? {
        didSet {
            scrollEdgeAppearance = scrollEdgeAppearance?.copied()
            took(scrollEdgeAppearance, "scrollEdgeAppearance")
        }
    }
    open override var backgroundColor: UIColor? { didSet { restyle() } }
    open var barTintColor: UIColor? { didSet { said("barTintColor") } }
    open var unselectedItemTintColor: UIColor? { didSet { said("unselectedItemTintColor", asOnApple: true) } }
    open var isTranslucent = true { didSet { said("isTranslucent") } }
    open var shadowImage: UIImage? { didSet { said("shadowImage") } }
    open var backgroundImage: UIImage? { didSet { said("backgroundImage") } }
    open override var tintColor: UIColor! { didSet { said("tintColor", asOnApple: true) } }
    open override var isHidden: Bool { didSet { said("isHidden") } }

    private func said(_ setting: String, asOnApple: Bool = false) { ignore("UITabBar.appearance().\(setting)", asOnApple: asOnApple) }
    private func took(_ look: UITabBarAppearance?, _ name: String) {
        guard let look else { return restyle() }
        let normal = look.stackedLayoutAppearance.normal
        if look.backgroundColor != nil { said("\(name).backgroundColor", asOnApple: true) }
        if normal.iconColor != nil || !normal.titleTextAttributes.isEmpty { said("\(name).stackedLayoutAppearance.normal", asOnApple: true) }
        for setting in look.unseen() { said("\(name).\(setting)") }
        restyle()
    }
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

    private func said(_ setting: String) { ignore("UITableView.appearance().\(setting)", asOnApple: true) }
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

    private func said(_ setting: String) { ignore("UITableViewCell.appearance().\(setting)", asOnApple: true) }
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

private final class ViewProxy: UIView {
    static let shared = ViewProxy()
    override var tintColor: UIColor! { didSet { said("tintColor") } }
    override var backgroundColor: UIColor? { didSet { said("backgroundColor") } }
    private func said(_ setting: String) { ignore("UIView.appearance(whenContainedInInstancesOf:).\(setting)") }
}
extension UIView {
    /// Apps set the buttons of alerts with it.
    public static func appearance(whenContainedInInstancesOf types: [AnyObject.Type]) -> UIView { ViewProxy.shared }
}
