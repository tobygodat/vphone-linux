@_exported import UIKit
@_exported import Vision
@_spi(Resources) import SwiftUI
@_spi(Resources) import UIKit

/// Never made, because no camera takes a page.
open class VNDocumentCameraScan: NSObject, @unchecked Sendable {
    override init() {}
    open var pageCount: Int { 0 }
    open var title: String { "" }
    open func imageOfPage(at index: Int) -> UIImage { UIImage() }
}

@preconcurrency @MainActor public protocol VNDocumentCameraViewControllerDelegate: AnyObject {
    func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan)
    func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController)
    func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: any Error)
}
extension VNDocumentCameraViewControllerDelegate {
    public func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {}
    public func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {}
    public func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: any Error) {}
}

/// Names the document camera. Cancel tells the delegate, which closes the screen, as on iOS.
open class VNDocumentCameraViewController: _PlaceholderController {
    open class var isSupported: Bool { false }
    open weak var delegate: (any VNDocumentCameraViewControllerDelegate)?
    open override func viewDidLoad() {
        super.viewDidLoad()
        placeholder.name = "Document camera"
        placeholder.button = ("Cancel", { [unowned self] in delegate?.documentCameraViewControllerDidCancel(self) })
    }
    open override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        SideEffects.reached("VNDocumentCameraViewController", "a placeholder is shown, because there is no camera")
    }
}

public enum RecognizedItem: Identifiable, Sendable {
    public struct Bounds: Hashable, Sendable {
        public let topLeft, topRight, bottomRight, bottomLeft: CGPoint
    }
    public struct Text: Identifiable, Sendable {
        public let id: UUID
        public let transcript: String
        public let bounds: Bounds
    }
    public struct Barcode: Identifiable, Sendable {
        public let id: UUID
        public let payloadStringValue: String?
        public let bounds: Bounds
    }
    case text(Text), barcode(Barcode)
    public var id: UUID {
        switch self {
        case .text(let text): text.id
        case .barcode(let code): code.id
        }
    }
    public var bounds: Bounds {
        switch self {
        case .text(let text): text.bounds
        case .barcode(let code): code.bounds
        }
    }
}

@preconcurrency @MainActor public protocol DataScannerViewControllerDelegate: AnyObject {
    func dataScannerDidZoom(_ dataScanner: DataScannerViewController)
    func dataScanner(_ dataScanner: DataScannerViewController, didTapOn item: RecognizedItem)
    func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem])
    func dataScanner(_ dataScanner: DataScannerViewController, didUpdate updatedItems: [RecognizedItem], allItems: [RecognizedItem])
    func dataScanner(_ dataScanner: DataScannerViewController, didRemove removedItems: [RecognizedItem], allItems: [RecognizedItem])
    func dataScanner(_ dataScanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable)
}
extension DataScannerViewControllerDelegate {
    public func dataScannerDidZoom(_ dataScanner: DataScannerViewController) {}
    public func dataScanner(_ dataScanner: DataScannerViewController, didTapOn item: RecognizedItem) {}
    public func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {}
    public func dataScanner(_ dataScanner: DataScannerViewController, didUpdate updatedItems: [RecognizedItem], allItems: [RecognizedItem]) {}
    public func dataScanner(_ dataScanner: DataScannerViewController, didRemove removedItems: [RecognizedItem], allItems: [RecognizedItem]) {}
    public func dataScanner(_ dataScanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {}
}

/// Names the scanner. It never starts, as on a device that can't scan.
open class DataScannerViewController: _PlaceholderController {
    public enum ScanningUnavailable: Error, Sendable { case unsupported, cameraRestricted }
    public enum QualityLevel: Sendable { case balanced, fast, accurate }
    public enum TextContentType: Hashable, Sendable {
        case dateTimeDuration, emailAddress, flightNumber, fullStreetAddress, shipmentTrackingNumber, telephoneNumber, URL, currency
    }
    public struct RecognizedDataType: Hashable, Sendable {
        private let name: String, languages: [String], content: TextContentType?, codes: [VNBarcodeSymbology]
        public static func text(languages: [String] = [], textContentType: TextContentType? = nil) -> Self {
            Self(name: "text", languages: languages, content: textContentType, codes: [])
        }
        public static func barcode(symbologies: [VNBarcodeSymbology] = []) -> Self { Self(name: "barcode", languages: [], content: nil, codes: symbologies) }
    }

    open class var isSupported: Bool { false }
    open class var isAvailable: Bool { false }
    open class var supportedTextRecognitionLanguages: [String] { [] }

    open weak var delegate: (any DataScannerViewControllerDelegate)?
    public let recognizedDataTypes: Set<RecognizedDataType>
    public let qualityLevel: QualityLevel
    public let recognizesMultipleItems, isHighFrameRateTrackingEnabled, isPinchToZoomEnabled, isGuidanceEnabled, isHighlightingEnabled: Bool
    open var regionOfInterest: CGRect?
    open var isScanning: Bool { false }
    open var zoomFactor = 1.0
    open var minZoomFactor: Double { 1 }
    open var maxZoomFactor: Double { 1 }
    public let overlayContainerView = UIView()
    open var recognizedItems: AsyncStream<[RecognizedItem]> { AsyncStream { $0.finish() } }

    public init(
        recognizedDataTypes: Set<RecognizedDataType>, qualityLevel: QualityLevel = .balanced, recognizesMultipleItems: Bool = false,
        isHighFrameRateTrackingEnabled: Bool = true, isPinchToZoomEnabled: Bool = true, isGuidanceEnabled: Bool = true, isHighlightingEnabled: Bool = false
    ) {
        (self.recognizedDataTypes, self.qualityLevel, self.recognizesMultipleItems) = (recognizedDataTypes, qualityLevel, recognizesMultipleItems)
        (self.isHighFrameRateTrackingEnabled, self.isPinchToZoomEnabled) = (isHighFrameRateTrackingEnabled, isPinchToZoomEnabled)
        (self.isGuidanceEnabled, self.isHighlightingEnabled) = (isGuidanceEnabled, isHighlightingEnabled)
        super.init(nibName: nil, bundle: nil)
    }
    public required init?(coder: NSCoder) { fatalError("DataScannerViewController has no storyboard form.") }

    open override func viewDidLoad() {
        super.viewDidLoad()
        placeholder.name = "Data scanner"
    }
    private func unavailable(_ call: String) -> ScanningUnavailable {
        SideEffects.reached("DataScannerViewController.\(call)", "it fails, because there is no camera")
        return .unsupported
    }
    open func startScanning() throws { throw unavailable("startScanning") }
    open func stopScanning() {}
    open func capturePhoto() async throws -> UIImage { throw unavailable("capturePhoto") }
}
