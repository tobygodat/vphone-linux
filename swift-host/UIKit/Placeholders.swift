@_spi(Resources) import SwiftUI

/// Stands where Apple would show something that the host has no real one of, and names it.
open class _PlaceholderView: UIView {
    public var name = "" { didSet { changed() } }
    public var detail: String? { didSet { changed() } }
    public var button: (title: String, action: () -> Void)? { didSet { changed() } }

    @_spi(Resources) open override var content: Group? {
        Group(any: ZStack {
            Color(.secondarySystemBackground)
            VStack(spacing: 6) {
                Text(verbatim: name).font(.headline).foregroundColor(Color(.label))
                if let detail { Text(verbatim: detail).font(.footnote).foregroundColor(Color(.secondaryLabel)).multilineTextAlignment(.center).lineLimit(4) }
                if let button { Button(button.title, action: button.action).padding(.top, 8) }
            }.padding(12)
        })
    }
}

/// A system screen that the host only names. Its button closes it, as the system's own does.
open class _PlaceholderController: UIViewController {
    public let placeholder = _PlaceholderView()
    open override func loadView() { view = placeholder }
}

open class UIActivity: NSObject {
    public struct ActivityType: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public init(_ rawValue: String) { self.rawValue = rawValue }
        public static let postToFacebook = Self("com.apple.UIKit.activity.PostToFacebook"), postToTwitter = Self("com.apple.UIKit.activity.PostToTwitter")
        public static let message = Self("com.apple.UIKit.activity.Message"), mail = Self("com.apple.UIKit.activity.Mail")
        public static let print = Self("com.apple.UIKit.activity.Print"), copyToPasteboard = Self("com.apple.UIKit.activity.CopyToPasteboard")
        public static let assignToContact = Self("com.apple.UIKit.activity.AssignToContact"), saveToCameraRoll = Self("com.apple.UIKit.activity.SaveToCameraRoll")
        public static let addToReadingList = Self("com.apple.UIKit.activity.AddToReadingList"), airDrop = Self("com.apple.UIKit.activity.AirDrop")
    }
}

/// Names what the app shares. A check sees it with ["did", "share", text].
open class UIActivityViewController: _PlaceholderController {
    public typealias CompletionWithItemsHandler = (UIActivity.ActivityType?, Bool, [Any]?, (any Error)?) -> Void
    open var completionWithItemsHandler: CompletionWithItemsHandler?
    open var excludedActivityTypes: [UIActivity.ActivityType]?
    private let shared: String

    public init(activityItems: [Any], applicationActivities: [UIActivity]?) {
        shared = activityItems.map { item in
            switch item {
            case let url as URL: url.absoluteString
            case is UIImage: "image"
            case let text as String: text
            default: String(describing: type(of: item))
            }
        }.joined(separator: ", ")
        super.init(nibName: nil, bundle: nil)
        (placeholder.name, placeholder.detail) = ("Share", shared)
        placeholder.button = ("Close", { [unowned self] in
            completionWithItemsHandler?(nil, false, nil, nil)
            closeScreen()
        })
    }
    public required init?(coder: NSCoder) { nil }

    open override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        SideEffects.reached("UIActivityViewController", "a placeholder names what is shared")
        SideEffects.record("share", shared)
    }
}

/// Shows its top controller, without a bar.
open class UINavigationController: UIViewController {
    open weak var delegate: (any UINavigationControllerDelegate)?
    public var viewControllers: [UIViewController] { children }
    public var topViewController: UIViewController? { children.last }

    public override init(nibName: String? = nil, bundle: Bundle? = nil) { super.init(nibName: nibName, bundle: bundle) }
    public convenience init(rootViewController: UIViewController) {
        self.init(nibName: nil, bundle: nil)
        addChild(rootViewController)
    }
    public required init?(coder: NSCoder) { nil }

    open func pushViewController(_ controller: UIViewController, animated: Bool) {
        addChild(controller)
        if isViewLoaded { showTop() }
    }
    @discardableResult open func popViewController(animated: Bool) -> UIViewController? {
        guard children.count > 1, let top = children.last else { return nil }
        top.removeFromParent()
        showTop()
        return top
    }
    open func setViewControllers(_ controllers: [UIViewController], animated: Bool) {
        for child in children { child.removeFromParent() }
        for controller in controllers { addChild(controller) }
        if isViewLoaded { showTop() }
    }
    open override func viewDidLoad() {
        super.viewDidLoad()
        showTop()
    }
    private func showTop() {
        guard let top = topViewController?.view else { return }
        SideEffects.reached("UINavigationController", "it shows its top screen without a navigation bar")
        for view in view.subviews { view.removeFromSuperview() }
        top.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(top)
    }
}
@preconcurrency @MainActor public protocol UINavigationControllerDelegate: AnyObject {}

@preconcurrency @MainActor public protocol UIImagePickerControllerDelegate: AnyObject {
    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any])
    func imagePickerControllerDidCancel(_ picker: UIImagePickerController)
}
extension UIImagePickerControllerDelegate {
    public func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {}
    public func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { picker.closeScreen() }
}

/// The phone has no camera and no photos, so a person can only cancel.
open class UIImagePickerController: UINavigationController {
    public enum SourceType: Int, Sendable { case photoLibrary, camera, savedPhotosAlbum }
    public enum CameraDevice: Int, Sendable { case rear, front }
    public struct InfoKey: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let originalImage = Self(rawValue: "UIImagePickerControllerOriginalImage")
        public static let editedImage = Self(rawValue: "UIImagePickerControllerEditedImage")
        public static let mediaType = Self(rawValue: "UIImagePickerControllerMediaType")
        public static let imageURL = Self(rawValue: "UIImagePickerControllerImageURL"), mediaURL = Self(rawValue: "UIImagePickerControllerMediaURL")
    }
    open class func isSourceTypeAvailable(_ type: SourceType) -> Bool {
        if type == .camera { SideEffects.reached("UIImagePickerController.isSourceTypeAvailable(.camera)", "there is no camera") }
        return type != .camera
    }
    open var sourceType = SourceType.photoLibrary { didSet { placeholder.name = sourceType == .camera ? "Camera" : "Photos" } }
    open var allowsEditing = false
    open var mediaTypes = ["public.image"]
    open var cameraDevice = CameraDevice.rear
    private let placeholder = _PlaceholderView()

    public override init(nibName: String? = nil, bundle: Bundle? = nil) {
        super.init(nibName: nibName, bundle: bundle)
        placeholder.name = "Photos"
        placeholder.button = ("Cancel", { [unowned self] in
            if let delegate = delegate as? any UIImagePickerControllerDelegate { delegate.imagePickerControllerDidCancel(self) } else { closeScreen() }
        })
    }
    public required init?(coder: NSCoder) { nil }
    open override func loadView() { view = placeholder }
    open override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        SideEffects.reached("UIImagePickerController", "there are no photos and no camera")
    }
}
