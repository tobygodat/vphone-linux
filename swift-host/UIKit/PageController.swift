@_spi(Resources) import SwiftUI

@preconcurrency @MainActor public protocol UIPageViewControllerDataSource: NSObjectProtocol {
    func pageViewController(_ pageViewController: UIPageViewController, viewControllerBefore viewController: UIViewController) -> UIViewController?
    func pageViewController(_ pageViewController: UIPageViewController, viewControllerAfter viewController: UIViewController) -> UIViewController?
    func presentationCount(for pageViewController: UIPageViewController) -> Int
    func presentationIndex(for pageViewController: UIPageViewController) -> Int
}
extension UIPageViewControllerDataSource {
    public func presentationCount(for pageViewController: UIPageViewController) -> Int { 0 }
    public func presentationIndex(for pageViewController: UIPageViewController) -> Int { 0 }
}

@preconcurrency @MainActor public protocol UIPageViewControllerDelegate: NSObjectProtocol {
    func pageViewController(_ pageViewController: UIPageViewController, willTransitionTo pendingViewControllers: [UIViewController])
    func pageViewController(
        _ pageViewController: UIPageViewController, didFinishAnimating finished: Bool,
        previousViewControllers: [UIViewController], transitionCompleted completed: Bool)
}
extension UIPageViewControllerDelegate {
    public func pageViewController(_ pageViewController: UIPageViewController, willTransitionTo pendingViewControllers: [UIViewController]) {}
    public func pageViewController(
        _ pageViewController: UIPageViewController, didFinishAnimating finished: Bool,
        previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {}
}

/// Shows one controller at a time. A swipe asks the data source for its neighbor.
@preconcurrency @MainActor open class UIPageViewController: UIViewController {
    public enum TransitionStyle: Int, Sendable { case pageCurl, scroll }
    public enum NavigationOrientation: Int, Sendable { case horizontal, vertical }
    public enum NavigationDirection: Int, Sendable { case forward, reverse }
    public enum SpineLocation: Int, Sendable { case none, min, mid, max }
    public struct OptionsKey: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let spineLocation = Self(rawValue: "UIPageViewControllerOptionSpineLocationKey")
        public static let interPageSpacing = Self(rawValue: "UIPageViewControllerOptionInterPageSpacingKey")
    }

    public let transitionStyle: TransitionStyle
    public let navigationOrientation: NavigationOrientation
    open weak var dataSource: (any UIPageViewControllerDataSource)?
    open weak var delegate: (any UIPageViewControllerDelegate)?
    open var isDoubleSided = false
    open private(set) var viewControllers: [UIViewController]?

    /// Every page so far. A page that comes back has kept its state.
    fileprivate private(set) var visited: [UIViewController] = []
    fileprivate private(set) var dots: (count: Int, index: Int)?
    private var isShown = false

    public init(transitionStyle: TransitionStyle, navigationOrientation: NavigationOrientation, options: [OptionsKey: Any]? = nil) {
        (self.transitionStyle, self.navigationOrientation) = (transitionStyle, navigationOrientation)
        super.init()
        if transitionStyle == .pageCurl { SideEffects.reached("UIPageViewController", "the pages don't curl") }
    }
    public required init?(coder: NSCoder) { nil }

    open override func loadView() { view = PagerView(self) }

    open func setViewControllers(
        _ viewControllers: [UIViewController]?, direction: NavigationDirection, animated: Bool, completion: ((Bool) -> Void)? = nil
    ) {
        guard let page = viewControllers?.first, viewControllers?.count == 1 else {
            return Launch.fail("UIPageViewController.setViewControllers: the host shows one page at a time.")
        }
        put(page)
        countPages()
        completion?(true)
    }

    fileprivate func turn(_ step: Int) {
        guard let dataSource, let page = viewControllers?.first,
              let next = step > 0 ? dataSource.pageViewController(self, viewControllerAfter: page) : dataSource.pageViewController(self, viewControllerBefore: page)
        else { return }
        delegate?.pageViewController(self, willTransitionTo: [next])
        put(next)
        if let dots { self.dots?.index = min(max(dots.index + step, 0), dots.count - 1) }
        delegate?.pageViewController(self, didFinishAnimating: true, previousViewControllers: [page], transitionCompleted: true)
    }

    private func put(_ page: UIViewController) {
        let old = viewControllers?.first
        guard page !== old else { return }
        addChild(page)
        viewControllers = [page]
        if !visited.contains(where: { $0 === page }) { visited.append(page) }
        if isShown {
            page.view.enterWindow(true)
            page.show(true)
            old?.show(false)
            old?.view.enterWindow(false)
        }
        old?.removeFromParent()
        page.didMove(toParent: self)
        viewIfLoaded?.changed()
    }

    private func countPages() {
        guard let dataSource, transitionStyle == .scroll, navigationOrientation == .horizontal else { return dots = nil }
        let count = dataSource.presentationCount(for: self)
        dots = count > 0 ? (count, min(max(dataSource.presentationIndex(for: self), 0), count - 1)) : nil
        viewIfLoaded?.changed()
    }

    override func show(_ isShown: Bool) {
        self.isShown = isShown
        viewControllers?.first?.view.enterWindow(isShown)
        super.show(isShown)
    }
}

private final class PagerView: UIView {
    private unowned let pager: UIPageViewController
    init(_ pager: UIPageViewController) {
        self.pager = pager
        super.init(frame: .zero)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .vertical)
    }
    required init?(coder: NSCoder) { nil }
    override var hasOwnSize: (width: Bool, height: Bool) { (true, true) }
    override var content: Group? {
        guard let page = pager.viewControllers?.first else { return Group(any: Color.clear) }
        let shown = Binding(get: { ObjectIdentifier(page) }, set: { _ in })
        let pages = pager.visited.map { (id: ObjectIdentifier($0), view: $0.view!) }
        return Group(any: TabView(selection: shown) { ForEach(pages, id: \.id) { $0.view.hosted.tag($0.id) } }
            .turned(dots: pager.dots) { [unowned pager] in pager.turn($0) }.frame(maxWidth: .infinity, maxHeight: .infinity))
    }
}
