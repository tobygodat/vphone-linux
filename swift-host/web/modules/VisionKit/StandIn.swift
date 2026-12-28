import Foundation
import UIKit

@_silgen_name("vphone_report") private func report(_ call: String, _ note: String)

public struct VNDocumentCameraScan {
    private let pages: [UIImage]
    public var pageCount: Int { pages.count }
    public func imageOfPage(at index: Int) -> UIImage { pages[index] }
}

@MainActor public protocol VNDocumentCameraViewControllerDelegate: AnyObject {
    func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController)
    func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: any Error)
    func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan)
}

@preconcurrency @MainActor public class VNDocumentCameraViewController: UIViewController {
    public static var isSupported: Bool {
        report("VNDocumentCameraViewController", "there is no document camera")
        return false
    }

    public weak var delegate: (any VNDocumentCameraViewControllerDelegate)?
}

public enum RecognizedItem: Identifiable {
    public struct Text {
        public let id: UUID
        public let transcript: String
    }
    public struct Barcode {
        public let id: UUID
        public let payloadStringValue: String?
    }
    case text(Text)
    case barcode(Barcode)

    public var id: UUID {
        switch self {
        case .text(let text): text.id
        case .barcode(let barcode): barcode.id
        }
    }
}

@MainActor public protocol DataScannerViewControllerDelegate: AnyObject {
    func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem])
    func dataScanner(_ dataScanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable)
}

@MainActor public class DataScannerViewController: UIViewController {
    public enum QualityLevel { case fast, balanced, accurate }
    public enum ScanningUnavailable: Error { case unsupported, cameraRestricted }
    public enum RecognizedDataType: Hashable {
        case text(languages: [String] = [])
        case barcode(symbologies: [String] = [])
    }

    public static var isSupported: Bool {
        report("DataScannerViewController", "scanning is unavailable")
        return false
    }

    public static var isAvailable: Bool { isSupported }
    public var isScanning: Bool { false }
    public weak var delegate: (any DataScannerViewControllerDelegate)?

    public convenience init(recognizedDataTypes: Set<RecognizedDataType>, qualityLevel: QualityLevel = .balanced,
                            recognizesMultipleItems: Bool = false, isHighFrameRateTrackingEnabled: Bool = true,
                            isPinchToZoomEnabled: Bool = true, isGuidanceEnabled: Bool = true, isHighlightingEnabled: Bool = false) {
        self.init()
    }

    public func startScanning() throws {
        report("DataScannerViewController.startScanning", "scanning is unavailable")
        throw ScanningUnavailable.unsupported
    }

    public func stopScanning() {}

    public func capturePhoto() async throws -> UIImage {
        report("DataScannerViewController.capturePhoto", "there is no camera")
        throw ScanningUnavailable.unsupported
    }
}
