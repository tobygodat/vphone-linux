@_spi(Resources) import SwiftUI

/// Only what a window needs. The host draws SwiftUI views, not UIKit's.
@preconcurrency @MainActor open class UIView: UIResponder {
    public var frame: CGRect
    public var bounds: CGRect { CGRect(origin: .zero, size: frame.size) }
    public var isHidden = false
    public var tag = 0
    /// Apple's distances from the screen's edges on this iPhone.
    public var safeAreaInsets: UIEdgeInsets { UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0) }

    public init(frame: CGRect) { self.frame = frame }
    public required init?(coder: NSCoder) { nil }

    public var tintColor: UIColor! = .tintColor { didSet { SideEffects.ignore("\(type(of: self)).tintColor") } }
    public var backgroundColor: UIColor? { didSet { SideEffects.ignore("\(type(of: self)).backgroundColor") } }
    public var overrideUserInterfaceStyle = UIUserInterfaceStyle.unspecified {
        didSet { if overrideUserInterfaceStyle == .dark { SideEffects.ignore("\(type(of: self)).overrideUserInterfaceStyle: the host draws light mode.") } }
    }

    @discardableResult open func endEditing(_ force: Bool) -> Bool { Launch.endEditing() }
}

/// Only what a hosting controller needs.
@preconcurrency @MainActor open class UIViewController: UIResponder {
    public var title: String?
    public var overrideUserInterfaceStyle = UIUserInterfaceStyle.unspecified {
        didSet { if overrideUserInterfaceStyle == .dark { SideEffects.ignore("\(type(of: self)).overrideUserInterfaceStyle: the host draws light mode.") } }
    }
    public private(set) lazy var view: UIView! = UIView(frame: UIScreen.main.bounds)
    public var presentedViewController: UIViewController? {
        if Launch.showsSheet { Launch.fail("UIViewController.presentedViewController: the host has no controller for SwiftUI's own sheets and dialogs.") }
        return nil
    }

    public init(nibName: String? = nil, bundle: Bundle? = nil) {
        if let nibName { Launch.fail("\(nibName).xib: the host can't load nib files.") }
    }
    public required init?(coder: NSCoder) { nil }

    open func present(_ controller: UIViewController, animated: Bool, completion: (() -> Void)? = nil) {
        Launch.fail("UIViewController.present: the host can't show \(type(of: controller)).")
    }
    open func dismiss(animated: Bool, completion: (() -> Void)? = nil) {
        Launch.fail("UIViewController.dismiss: the host can't close anything from UIKit. Use SwiftUI's dismiss.")
    }
}

@MainActor protocol HostingController: UIViewController {
    var hosted: any View { get }
}

/// Puts a SwiftUI view in a window.
@preconcurrency @MainActor open class UIHostingController<Content: View>: UIViewController, HostingController {
    public var rootView: Content { didSet { WindowRoot.shared.changed() } }
    var hosted: any View { rootView }

    public init(rootView: Content) {
        self.rootView = rootView
        super.init(nibName: nil, bundle: nil)
    }
    public init?(coder: NSCoder, rootView: Content) { return nil }
    public required init?(coder: NSCoder) { return nil }
}
