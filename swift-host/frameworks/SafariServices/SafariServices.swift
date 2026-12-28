@_exported import UIKit
@_spi(Resources) import UIKit
@_spi(Resources) import SwiftUI

@preconcurrency @MainActor public protocol SFSafariViewControllerDelegate: AnyObject {
    func safariViewControllerDidFinish(_ controller: SFSafariViewController)
    func safariViewController(_ controller: SFSafariViewController, didCompleteInitialLoad didLoadSuccessfully: Bool)
}
extension SFSafariViewControllerDelegate {
    public func safariViewControllerDidFinish(_ controller: SFSafariViewController) {}
    public func safariViewController(_ controller: SFSafariViewController, didCompleteInitialLoad didLoadSuccessfully: Bool) {}
}

/// Names the page and loads nothing. Done closes it.
open class SFSafariViewController: _PlaceholderController {
    public final class Configuration: NSObject {
        public var entersReaderIfAvailable = false
        public var barCollapsingEnabled = true
    }
    public enum DismissButtonStyle: Int, Sendable { case done, close, cancel }

    open weak var delegate: (any SFSafariViewControllerDelegate)?
    open var preferredBarTintColor: UIColor?
    open var preferredControlTintColor: UIColor? { didSet { placeholder.tintColor = preferredControlTintColor } }
    open var dismissButtonStyle = DismissButtonStyle.done
    public let configuration: Configuration
    private let url: URL

    public init(url: URL, configuration: Configuration) {
        guard ["http", "https"].contains(url.scheme?.lowercased()) else {
            fatalError("The specified URL has an unsupported scheme. Only HTTP and HTTPS URLs are supported.")
        }
        (self.url, self.configuration) = (url, configuration)
        super.init(nibName: nil, bundle: nil)
        (placeholder.name, placeholder.detail) = ("Safari", url.absoluteString)
        placeholder.button = ("Done", { [unowned self] in
            delegate?.safariViewControllerDidFinish(self)
            closeScreen()
        })
    }
    public convenience init(url: URL) { self.init(url: url, configuration: Configuration()) }
    public convenience init(url: URL, entersReaderIfAvailable: Bool) {
        let configuration = Configuration()
        configuration.entersReaderIfAvailable = entersReaderIfAvailable
        self.init(url: url, configuration: configuration)
    }
    public required init?(coder: NSCoder) { nil }

    open override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        SideEffects.reached("SFSafariViewController", "a placeholder names the page, which is not loaded")
    }
}
