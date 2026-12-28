@_exported import UIKit
@_spi(Resources) import SwiftUI
@_spi(Resources) import UIKit

public protocol QLPreviewItem: NSObjectProtocol {
    var previewItemURL: URL? { get }
    var previewItemTitle: String? { get }
}
extension QLPreviewItem { public var previewItemTitle: String? { nil } }
extension NSURL: QLPreviewItem { public var previewItemURL: URL? { absoluteURL } }

public enum QLPreviewItemEditingMode: Int, Sendable { case disabled, updateContents, createCopy }

@preconcurrency @MainActor public protocol QLPreviewControllerDataSource: AnyObject {
    func numberOfPreviewItems(in controller: QLPreviewController) -> Int
    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem
}
@preconcurrency @MainActor public protocol QLPreviewControllerDelegate: AnyObject {
    func previewControllerWillDismiss(_ controller: QLPreviewController)
    func previewControllerDidDismiss(_ controller: QLPreviewController)
    func previewController(_ controller: QLPreviewController, editingModeFor previewItem: any QLPreviewItem) -> QLPreviewItemEditingMode
    func previewController(_ controller: QLPreviewController, didUpdateContentsOf previewItem: any QLPreviewItem)
    func previewController(_ controller: QLPreviewController, didSaveEditedCopyOf previewItem: any QLPreviewItem, at modifiedContentsURL: URL)
}
extension QLPreviewControllerDelegate {
    public func previewControllerWillDismiss(_ controller: QLPreviewController) {}
    public func previewControllerDidDismiss(_ controller: QLPreviewController) {}
    public func previewController(_ controller: QLPreviewController, editingModeFor previewItem: any QLPreviewItem) -> QLPreviewItemEditingMode { .disabled }
    public func previewController(_ controller: QLPreviewController, didUpdateContentsOf previewItem: any QLPreviewItem) {}
    public func previewController(_ controller: QLPreviewController, didSaveEditedCopyOf previewItem: any QLPreviewItem, at modifiedContentsURL: URL) {}
}

/// Names the file and doesn't open it. Done closes it.
open class QLPreviewController: _PlaceholderController {
    open weak var dataSource: (any QLPreviewControllerDataSource)?
    open weak var delegate: (any QLPreviewControllerDelegate)?
    open var currentPreviewItemIndex = 0 { didSet { refreshCurrentPreviewItem() } }
    open private(set) var currentPreviewItem: (any QLPreviewItem)?

    open class func canPreview(_ item: any QLPreviewItem) -> Bool { item.previewItemURL?.isFileURL == true }

    open func reloadData() {
        let count = dataSource?.numberOfPreviewItems(in: self) ?? 0
        currentPreviewItem = 0..<count ~= currentPreviewItemIndex ? dataSource?.previewController(self, previewItemAt: currentPreviewItemIndex) : nil
        placeholder.detail = currentPreviewItem.map { $0.previewItemTitle ?? $0.previewItemURL?.lastPathComponent ?? "" }
    }
    open func refreshCurrentPreviewItem() { if isViewLoaded { reloadData() } }

    open override func viewDidLoad() {
        super.viewDidLoad()
        placeholder.name = "Quick Look"
        placeholder.button = ("Done", { [unowned self] in
            delegate?.previewControllerWillDismiss(self)
            closeScreen()
            delegate?.previewControllerDidDismiss(self)
        })
    }
    open override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reloadData()
    }
    open override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        SideEffects.reached("QLPreviewController", "a placeholder names the file, which is not opened")
    }
}

private struct Preview: UIViewControllerRepresentable {
    let items: [URL], first: URL

    final class Coordinator: QLPreviewControllerDataSource {
        let items: [URL]
        init(_ items: [URL]) { self.items = items }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { items.count }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem { NSURL(string: items[index].absoluteString)! }
    }
    func makeCoordinator() -> Coordinator { Coordinator(items) }
    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        controller.currentPreviewItemIndex = items.firstIndex(of: first) ?? 0
        return controller
    }
    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}
}

extension View {
    public func quickLookPreview(_ item: Binding<URL?>) -> some View { quickLookPreview(item, in: item.wrappedValue.map { [$0] } ?? []) }

    /// Shows the chosen file, and clears the choice when the person closes it.
    public func quickLookPreview<Items: RandomAccessCollection>(_ selection: Binding<URL?>, in items: Items) -> some View where Items.Element == URL {
        let isShown = Binding(get: { selection.wrappedValue != nil }, set: { if !$0 { selection.wrappedValue = nil } })
        return fullScreenCover(isPresented: isShown) {
            Group { if let first = selection.wrappedValue { Preview(items: Array(items), first: first) } }
        }
    }
}
