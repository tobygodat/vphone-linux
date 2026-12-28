@_spi(Resources) import SwiftUI

/// A view that SwiftUI can show through `UIViewRepresentable`. The host turns it into the views that SwiftUI itself
/// draws, so UIKit's own layout and drawing never run.
/// The gestures of a view, once it has some. This keeps SwiftUI's gestures out of apps that add no recognizer.
@MainActor class ViewGestures {
    func attached(to shown: Group) -> Group { shown }
}

@preconcurrency @MainActor open class UIView: UIResponder {
    public enum ContentMode: Int, Sendable {
        case scaleToFill, scaleAspectFit, scaleAspectFill, redraw, center, top, bottom, left, right, topLeft, topRight, bottomLeft, bottomRight
    }
    public struct AutoresizingMask: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let flexibleLeftMargin = Self(rawValue: 1), flexibleWidth = Self(rawValue: 2), flexibleRightMargin = Self(rawValue: 4)
        public static let flexibleTopMargin = Self(rawValue: 8), flexibleHeight = Self(rawValue: 16), flexibleBottomMargin = Self(rawValue: 32)
    }
    public nonisolated static let noIntrinsicMetric: CGFloat = -1

    open var frame: CGRect { didSet { changed() } }
    open var bounds: CGRect {
        get { CGRect(origin: .zero, size: frame.size) }
        set { frame.size = newValue.size }
    }
    open var center: CGPoint {
        get { CGPoint(x: frame.midX, y: frame.midY) }
        set { frame.origin = CGPoint(x: newValue.x - frame.width / 2, y: newValue.y - frame.height / 2) }
    }
    open var isHidden = false { didSet { changed() } }
    open var alpha: CGFloat = 1 {
        willSet { if Self.isAnimating, !fades { keepOpacity() } }
        didSet { changed() }
    }
    static var isAnimating = false
    /// Whether the view shows its opacity even when it is 1.
    private var fades = false
    /// An animation needs an opacity to start from, so the screen is built once more with it before the change.
    private func keepOpacity() {
        fades = true
        withTransaction(Transaction(animation: nil)) { changed() }
        Hosted.willChange()
    }
    open var isOpaque = true
    /// Where `layoutMarginsGuide` ends. Set them before making constraints to it, because later changes don't move it.
    open var layoutMargins = UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
    public var tag = 0
    /// Apple's distances from the screen's edges on this iPhone.
    public var safeAreaInsets: UIEdgeInsets { UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0) }

    public init(frame: CGRect) { self.frame = frame }
    public override convenience init() { self.init(frame: .zero) }
    public required init?(coder: NSCoder) { nil }

    open var tintColor: UIColor! { get { ownTint ?? superview?.tintColor ?? .tintColor } set { ownTint = newValue; changed() } }
    var ownTint: UIColor? { didSet { if self is UIWindow { SideEffects.ignore("\(type(of: self)).tintColor") } } }
    open var backgroundColor: UIColor? {
        didSet {
            if self is UIWindow { SideEffects.ignore("\(type(of: self)).backgroundColor") }
            changed()
        }
    }
    public var overrideUserInterfaceStyle = UIUserInterfaceStyle.unspecified {
        didSet { Appearance.overrideWindow(dark: overrideUserInterfaceStyle == .unspecified ? nil : overrideUserInterfaceStyle == .dark) }
    }
    open var traitCollection: UITraitCollection { .current }

    @discardableResult open func endEditing(_ force: Bool) -> Bool { Launch.endEditing() }

    // MARK: Layers

    open class var layerClass: AnyClass { CALayer.self }
    public private(set) lazy var layer: CALayer = {
        let layer = (Self.layerClass as! CALayer.Type).init()
        layer.view = self
        return layer
    }()
    /// Of its scale, rotation and offset. The view keeps its room.
    open var transform: CGAffineTransform { get { layer.affineTransform() } set { layer.setAffineTransform(newValue) } }
    open var transform3D: CATransform3D { get { layer.transform } set { layer.transform = newValue } }
    open var clipsToBounds: Bool { get { layer.masksToBounds } set { layer.masksToBounds = newValue } }

    // MARK: Subviews

    public private(set) weak var superview: UIView?
    public private(set) var subviews: [UIView] = []
    public private(set) weak var window: UIWindow?

    open func addSubview(_ view: UIView) { insertSubview(view, at: view.superview === self ? subviews.count - 1 : subviews.count) }
    open func insertSubview(_ view: UIView, at index: Int) {
        view.removeFromSuperview()
        subviews.insert(view, at: min(max(index, 0), subviews.count))
        view.superview = self
        didAddSubview(view)
        view.didMoveToSuperview()
        if view.window !== window { view.enter(window) }
        changed()
    }
    open func insertSubview(_ view: UIView, belowSubview other: UIView) { insertSubview(view, at: subviews.firstIndex(of: other) ?? 0) }
    open func insertSubview(_ view: UIView, aboveSubview other: UIView) { insertSubview(view, at: subviews.firstIndex(of: other).map { $0 + 1 } ?? subviews.count) }
    open func removeFromSuperview() {
        guard let superview else { return }
        superview.subviews.removeAll { $0 === self }
        self.superview = nil
        didMoveToSuperview()
        if window != nil { enter(nil) }
        superview.changed()
    }
    open func bringSubviewToFront(_ view: UIView) { if view.superview === self { insertSubview(view, at: subviews.count) } }
    open func sendSubviewToBack(_ view: UIView) { if view.superview === self { insertSubview(view, at: 0) } }
    open func viewWithTag(_ tag: Int) -> UIView? {
        self.tag == tag ? self : subviews.lazy.compactMap { $0.viewWithTag(tag) }.first
    }
    open func isDescendant(of view: UIView) -> Bool { self === view || superview?.isDescendant(of: view) == true }
    open func didAddSubview(_ subview: UIView) {}
    open func didMoveToSuperview() {}
    open func didMoveToWindow() {}

    func enterWindow(_ isShown: Bool) { enter(isShown ? UIWindowScene.hosted ?? UIWindowScene.main.keyWindow : nil) }
    private func enter(_ window: UIWindow?) {
        self.window = window
        didMoveToWindow()
        for view in subviews { view.enter(window) }
    }

    // MARK: Layout

    open var contentMode = ContentMode.scaleToFill { didSet { changed() } }
    open var autoresizingMask: AutoresizingMask = [] { didSet { changed() } }
    open var translatesAutoresizingMaskIntoConstraints = true
    public internal(set) var constraints: [NSLayoutConstraint] = []
    /// The size that the view's content needs, or `noIntrinsicMetric` along an axis where any size will do.
    open var intrinsicContentSize: CGSize { CGSize(width: Self.noIntrinsicMetric, height: Self.noIntrinsicMetric) }
    private var hugging = (width: UILayoutPriority.defaultLow, height: UILayoutPriority.defaultLow)
    private var resistance = (width: UILayoutPriority.defaultHigh, height: UILayoutPriority.defaultHigh)

    open func contentHuggingPriority(for axis: NSLayoutConstraint.Axis) -> UILayoutPriority { axis == .horizontal ? hugging.width : hugging.height }
    open func setContentHuggingPriority(_ priority: UILayoutPriority, for axis: NSLayoutConstraint.Axis) {
        if axis == .horizontal { hugging.width = priority } else { hugging.height = priority }
        changed()
    }
    open func contentCompressionResistancePriority(for axis: NSLayoutConstraint.Axis) -> UILayoutPriority { axis == .horizontal ? resistance.width : resistance.height }
    open func setContentCompressionResistancePriority(_ priority: UILayoutPriority, for axis: NSLayoutConstraint.Axis) {
        if axis == .horizontal { resistance.width = priority } else { resistance.height = priority }
        changed()
    }
    open func invalidateIntrinsicContentSize() { changed() }
    open func sizeToFit() {}
    open func setNeedsLayout() { changed() }
    open func layoutIfNeeded() {}
    open func setNeedsDisplay() { changed() }
    open func layoutSubviews() {}
    /// Runs before the view is drawn for the first time and after `setNeedsUpdateConstraints`.
    open func updateConstraints() {}
    private var needsConstraints = true
    open func setNeedsUpdateConstraints() {
        needsConstraints = true
        changed()
    }
    open func needsUpdateConstraints() -> Bool { needsConstraints }
    open func updateConstraintsIfNeeded() {
        guard needsConstraints else { return }
        needsConstraints = false
        updateConstraints()
    }
    open class var requiresConstraintBasedLayout: Bool { false }
    /// The host calls none of these three. A view that draws itself stays empty.
    open func draw(_ rect: CGRect) {}
    open func traitCollectionDidChange(_ previous: UITraitCollection?) {}
    open func tintColorDidChange() {}
    open func setNeedsDisplay(_ rect: CGRect) { changed() }

    // MARK: Points

    /// Where the view is in its window, by the frames that the app has set.
    private var origin: CGPoint {
        var (x, y, view) = (CGFloat(0), CGFloat(0), self)
        while let above = view.superview { (x, y, view) = (x + view.frame.minX, y + view.frame.minY, above) }
        return CGPoint(x: x, y: y)
    }
    open func convert(_ point: CGPoint, from view: UIView?) -> CGPoint {
        let (there, here) = (view?.origin ?? .zero, origin)
        return CGPoint(x: point.x + there.x - here.x, y: point.y + there.y - here.y)
    }
    open func convert(_ point: CGPoint, to view: UIView?) -> CGPoint {
        let (there, here) = (view?.origin ?? .zero, origin)
        return CGPoint(x: point.x + here.x - there.x, y: point.y + here.y - there.y)
    }
    open func convert(_ rect: CGRect, from view: UIView?) -> CGRect { CGRect(origin: convert(rect.origin, from: view), size: rect.size) }
    open func convert(_ rect: CGRect, to view: UIView?) -> CGRect { CGRect(origin: convert(rect.origin, to: view), size: rect.size) }
    open func point(inside point: CGPoint, with event: UIEvent?) -> Bool { bounds.contains(point) }
    /// The host doesn't ask it where a tap goes.
    open func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isUserInteractionEnabled, !isHidden, alpha > 0.01, self.point(inside: point, with: event) else { return nil }
        return subviews.reversed().lazy.compactMap { $0.hitTest($0.convert(point, from: self), with: event) }.first ?? self
    }

    // MARK: Interaction and accessibility

    open var isUserInteractionEnabled = true { didSet { changed() } }
    open var isAccessibilityElement = false { didSet { changed() } }
    open var accessibilityLabel: String? { didSet { changed() } }
    open var accessibilityValue: String?
    open var accessibilityHint: String?
    open var accessibilityIdentifier: String? { didSet { changed() } }

    // MARK: Drawing

    var host: Hosted?
    var recognizers: ViewGestures?

    public final func changed() {
        var view = self
        while let above = view.superview { view = above }
        view.host?.changed()
    }

    /// What the view shows by itself, without its subviews and background. Nil for nothing.
    @_spi(Resources) open var content: Group? { nil }
    /// Whether `content` has a size of its own along each axis.
    @_spi(Resources) open var hasOwnSize: (width: Bool, height: Bool) { (false, false) }

    /// The subviews that their frames or constraints place. A stack view arranges its own.
    var placedSubviews: [UIView] { subviews }

    /// Whether VoiceOver reads the whole view as one text or control.
    var isElement: Bool { false }

    /// The view as SwiftUI shows it. SwiftUI decides the size, so the view hears of the screen's size until then.
    @_spi(Resources) public final var hosted: Group {
        if frame.size == .zero {
            frame.size = CGSize(width: UIScreen.main.bounds.width, height: UIScreen.main.bounds.height - 96)
            defer { frame.size = .zero }
            return arranged()
        }
        return arranged()
    }

    private func arranged() -> Group {
        let before = subviews.map(\.frame)
        layoutSubviews()
        if zip(subviews, before).contains(where: { $0.frame != $1 && $0.frame != bounds }) {
            SideEffects.reached("\(type(of: self)).layoutSubviews", "it was told that the view has the size of the screen")
        }
        return drawn()
    }

    /// `fills` says along which axes the superview chooses the size. The view's own priorities decide without it.
    final func drawn(fills: (width: Bool, height: Bool)? = nil) -> Group {
        updateConstraintsIfNeeded()
        let size = intrinsicSize
        let owns = (width: hasOwnSize.width || size.width != nil, height: hasOwnSize.height || size.height != nil)
        var shown = content ?? Group(any: Color.clear)
        // SwiftUI's ideal size of a view without a size of its own is zero, not the 10 points of a color.
        let ideal = (width: size.width ?? (fills == nil && !owns.width ? 0 : nil), height: size.height ?? (fills == nil && !owns.height ? 0 : nil))
        if ideal.width != nil || ideal.height != nil {
            shown = Group(any: shown.frame(idealWidth: ideal.width, idealHeight: ideal.height))
        }
        for view in placedSubviews { shown = Group(any: shown.overlay(alignment: .topLeading) { view.placed(in: self) }) }
        func may(_ fill: Bool?, _ owns: Bool, _ priority: UILayoutPriority) -> Bool { !owns || fill ?? (priority <= .defaultLow) }
        shown = shown.ownSize(grows: (may(fills?.width, owns.width, hugging.width), may(fills?.height, owns.height, hugging.height)),
                              shrinks: (may(fills?.width, owns.width, resistance.width), may(fills?.height, owns.height, resistance.height)), isElement: isElement)
        shown = layer.dress(shown, fill: backgroundColor.map { Color($0) })
        if let recognizers { shown = recognizers.attached(to: shown) }
        if let accessibilityLabel { shown = Group(any: shown.accessibilityLabel(accessibilityLabel)) }
        if let accessibilityIdentifier { shown = Group(any: shown.accessibilityIdentifier(accessibilityIdentifier)) }
        if isHidden || layer.isHidden { shown = Group(any: shown.hidden()) } else if alpha < 1 || fades { shown = Group(any: shown.opacity(Double(alpha))) }
        return isUserInteractionEnabled ? shown : Group(any: shown.disabled(true))
    }

    /// Text is measured when it is drawn, so views with a text answer through `hasOwnSize` instead.
    private var intrinsicSize: (width: Double?, height: Double?) {
        let own = hasOwnSize
        if own.width && own.height { return (nil, nil) }
        let size = intrinsicContentSize
        return (own.width || size.width < 0 ? nil : Double(size.width), own.height || size.height < 0 ? nil : Double(size.height))
    }

    private func placed(in parent: UIView) -> Group {
        if !translatesAutoresizingMaskIntoConstraints { return constrained(in: parent) }
        if frame == parent.bounds || autoresizingMask.isSuperset(of: [.flexibleWidth, .flexibleHeight]) { return drawn(fills: (true, true)) }
        // UIKit gives a view that nobody placed no size.
        guard frame.width > 0, frame.height > 0 else { return Group {} }
        return Group(any: drawn(fills: (true, true)).frame(width: Double(frame.width), height: Double(frame.height))
            .offset(x: Double(frame.minX), y: Double(frame.minY)))
    }
}

@preconcurrency @MainActor open class UIViewController: UIResponder {
    public var title: String? { didSet { viewIfLoaded?.changed() } }
    public var overrideUserInterfaceStyle = UIUserInterfaceStyle.unspecified {
        didSet { Appearance.overrideWindow(dark: overrideUserInterfaceStyle == .unspecified ? nil : overrideUserInterfaceStyle == .dark) }
    }
    public private(set) var viewIfLoaded: UIView?
    public var isViewLoaded: Bool { viewIfLoaded != nil }
    open var view: UIView! {
        get {
            if let viewIfLoaded { return viewIfLoaded }
            loadView()
            viewDidLoad()
            return viewIfLoaded
        }
        set {
            viewIfLoaded = newValue
            newValue?.layoutMargins = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
        }
    }
    public var presentedViewController: UIViewController? {
        if Launch.showsSheet { Launch.fail("UIViewController.presentedViewController: the host has no controller for SwiftUI's own sheets and dialogs.") }
        return nil
    }
    public private(set) weak var parent: UIViewController?
    public private(set) var children: [UIViewController] = []
    open var navigationController: UINavigationController? { parent as? UINavigationController ?? parent?.navigationController }

    public init(nibName: String? = nil, bundle: Bundle? = nil) {
        if let nibName { Launch.fail("\(nibName).xib: the host can't load nib files.") }
    }
    public required init?(coder: NSCoder) { nil }

    open func loadView() { view = UIView(frame: .zero) }
    open func viewDidLoad() {}
    open func viewWillAppear(_ animated: Bool) {}
    open func viewIsAppearing(_ animated: Bool) {}
    open func viewDidAppear(_ animated: Bool) {}
    open func viewWillDisappear(_ animated: Bool) {}
    open func viewDidDisappear(_ animated: Bool) {}
    open func viewWillLayoutSubviews() {}
    open func viewDidLayoutSubviews() {}
    /// The host calls none of these.
    open func traitCollectionDidChange(_ previous: UITraitCollection?) {}
    open func updateViewConstraints() {}
    open func didReceiveMemoryWarning() {}
    /// They change nothing here.
    open var preferredContentSize = CGSize.zero
    open var definesPresentationContext = false
    open var prefersHomeIndicatorAutoHidden: Bool { false }
    open func loadViewIfNeeded() { _ = view }

    open var supportedInterfaceOrientations: UIInterfaceOrientationMask { .allButUpsideDown }
    open var shouldAutorotate: Bool { true }
    open func setNeedsUpdateOfSupportedInterfaceOrientations() {}

    open var isEditing = false
    open func setEditing(_ editing: Bool, animated: Bool) { isEditing = editing }

    open var additionalSafeAreaInsets = UIEdgeInsets.zero {
        didSet { if additionalSafeAreaInsets != .zero { SideEffects.ignore("\(type(of: self)).additionalSafeAreaInsets") } }
    }
    open var modalPresentationStyle = UIModalPresentationStyle.automatic
    open var modalTransitionStyle = UIModalTransitionStyle.coverVertical
    open var isModalInPresentation = false
    private var popover: UIPopoverPresentationController?
    open var popoverPresentationController: UIPopoverPresentationController? {
        if popover == nil, modalPresentationStyle == .popover { popover = UIPopoverPresentationController(self) }
        return popover
    }
    private lazy var sheet = UISheetPresentationController(self)
    private lazy var presentation = UIPresentationController(self)
    open var sheetPresentationController: UISheetPresentationController? {
        [.automatic, .pageSheet, .formSheet].contains(modalPresentationStyle) ? sheet : nil
    }
    open var presentationController: UIPresentationController? { popoverPresentationController ?? sheetPresentationController ?? presentation }
    open func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {}
    open var preferredStatusBarStyle: UIStatusBarStyle { .default }
    open var prefersStatusBarHidden: Bool { false }
    open func setNeedsStatusBarAppearanceUpdate() {}

    open func addChild(_ child: UIViewController) {
        child.removeFromParent()
        children.append(child)
        child.parent = self
    }
    open func removeFromParent() {
        parent?.children.removeAll { $0 === self }
        parent = nil
    }
    open func willMove(toParent parent: UIViewController?) {}
    open func didMove(toParent parent: UIViewController?) {}

    /// Closes the SwiftUI screen that shows this controller.
    var close: () -> Void = {}
    @_spi(Resources) public final func closeScreen() { if let parent { parent.closeScreen() } else { close() } }

    func show(_ isShown: Bool) {
        startShowing(isShown, animated: false)
        endShowing(isShown, animated: false)
    }
    func startShowing(_ isShown: Bool, animated: Bool) {
        if isShown {
            viewWillAppear(animated)
            viewIsAppearing(animated)
            viewWillLayoutSubviews()
            viewDidLayoutSubviews()
        } else { viewWillDisappear(animated) }
        for child in children { child.startShowing(isShown, animated: animated) }
    }
    func endShowing(_ isShown: Bool, animated: Bool) {
        for child in children { child.endShowing(isShown, animated: animated) }
        if isShown { viewDidAppear(animated) } else { viewDidDisappear(animated) }
    }

    open func present(_ controller: UIViewController, animated: Bool, completion: (() -> Void)? = nil) {
        Launch.fail("UIViewController.present: the host can't show \(type(of: controller)).")
    }
    /// Closes the SwiftUI screen that shows this controller, as on iOS. A controller that no such screen shows stays.
    open func dismiss(animated: Bool, completion: (() -> Void)? = nil) {
        closeScreen()
        if let completion { Task { @MainActor in completion() } }
    }
}

@MainActor protocol HostingController: UIViewController {
    var hosted: any View { get }
}

/// Puts a SwiftUI view in a window.
@preconcurrency @MainActor open class UIHostingController<Content: View>: UIViewController, HostingController {
    public var rootView: Content {
        didSet {
            WindowRoot.shared.changed()
            viewIfLoaded?.changed()
        }
    }
    open override func loadView() { view = HostingView { [unowned self] in Group(any: rootView) } }
    var hosted: any View { rootView }

    public init(rootView: Content) {
        self.rootView = rootView
        super.init(nibName: nil, bundle: nil)
    }
    public init?(coder: NSCoder, rootView: Content) { return nil }
    public required init?(coder: NSCoder) { return nil }
}

/// SwiftUI views inside a UIKit view.
final class HostingView: UIView {
    private let shown: () -> Group
    init(_ shown: @escaping () -> Group) {
        self.shown = shown
        super.init(frame: .zero)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .vertical)
    }
    required init?(coder: NSCoder) { nil }
    override var content: Group? { Group(any: shown().frame(maxWidth: .infinity, maxHeight: .infinity)) }
    override var hasOwnSize: (width: Bool, height: Bool) { (true, true) }
}
