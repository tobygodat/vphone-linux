@_spi(Resources) import SwiftUI
import Foundation
@_spi(Resources) import UIKit
import UniformTypeIdentifiers

@preconcurrency @MainActor public protocol UIDocumentPickerDelegate: AnyObject {
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL])
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController)
}
extension UIDocumentPickerDelegate {
    public func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {}
    public func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {}
}

/// The phone has no files outside the app, so a person can only cancel.
open class UIDocumentPickerViewController: _PlaceholderController {
    open weak var delegate: (any UIDocumentPickerDelegate)?
    open var allowsMultipleSelection = false
    open var shouldShowFileExtensions = false
    open var directoryURL: URL?

    public convenience init(forOpeningContentTypes types: [UTType]) { self.init(forOpeningContentTypes: types, asCopy: false) }
    public init(forOpeningContentTypes types: [UTType], asCopy: Bool) {
        super.init(nibName: nil, bundle: nil)
        fill(nil)
    }
    public convenience init(forExporting urls: [URL]) { self.init(forExporting: urls, asCopy: false) }
    public init(forExporting urls: [URL], asCopy: Bool) {
        super.init(nibName: nil, bundle: nil)
        fill(urls.map(\.lastPathComponent).joined(separator: ", "))
    }
    public required init?(coder: NSCoder) { nil }

    private func fill(_ files: String?) {
        (placeholder.name, placeholder.detail) = ("Files", files)
        placeholder.button = ("Cancel", { [unowned self] in
            delegate?.documentPickerWasCancelled(self)
            closeScreen()
        })
    }

    open override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        SideEffects.reached("UIDocumentPickerViewController", "there are no files to pick and no place to save to, so a person can only cancel")
    }
}
