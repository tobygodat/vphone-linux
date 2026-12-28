@_exported import CoreGraphics
@_exported import CoreVideo
@_exported import Foundation
@_spi(Resources) import SwiftUI

public typealias VNConfidence = Float
public typealias VNRequestCompletionHandler = (VNRequest, (any Error)?) -> Void
public let VNRecognizeTextRequestRevision1 = 1, VNRecognizeTextRequestRevision2 = 2, VNRecognizeTextRequestRevision3 = 3
public let VNNormalizedIdentityRect = CGRect(x: 0, y: 0, width: 1, height: 1)

public struct VNImageOption: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let properties = Self(rawValue: "VNImageOptionProperties"), cameraIntrinsics = Self(rawValue: "VNImageOptionCameraIntrinsics")
}

public func VNImageRectForNormalizedRect(_ rect: CGRect, _ width: Int, _ height: Int) -> CGRect {
    CGRect(x: rect.minX * CGFloat(width), y: rect.minY * CGFloat(height), width: rect.width * CGFloat(width), height: rect.height * CGFloat(height))
}
public func VNImagePointForNormalizedPoint(_ point: CGPoint, _ width: Int, _ height: Int) -> CGPoint {
    CGPoint(x: point.x * CGFloat(width), y: point.y * CGFloat(height))
}

// MARK: What a request finds. The host looks at no picture, so an app never gets one of these.

open class VNObservation: NSObject, @unchecked Sendable {
    public let uuid = UUID()
    public let confidence: VNConfidence = 0
    override init() {}
}
open class VNDetectedObjectObservation: VNObservation, @unchecked Sendable {
    /// In parts of the picture, from the bottom left.
    public let boundingBox = CGRect.zero
}
open class VNFaceObservation: VNDetectedObjectObservation, @unchecked Sendable {}
open class VNRectangleObservation: VNDetectedObjectObservation, @unchecked Sendable {
    public let topLeft = CGPoint.zero, topRight = CGPoint.zero, bottomLeft = CGPoint.zero, bottomRight = CGPoint.zero
}
open class VNRecognizedText: NSObject, @unchecked Sendable {
    public let string = ""
    public let confidence: VNConfidence = 0
    override init() {}
    open func boundingBox(for range: Range<String.Index>) throws -> VNRectangleObservation? { nil }
}
open class VNRecognizedTextObservation: VNRectangleObservation, @unchecked Sendable {
    open func topCandidates(_ maxCandidateCount: Int) -> [VNRecognizedText] { [] }
}
public struct VNBarcodeSymbology: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = "VNBarcodeSymbology" + rawValue }
    public static let qr = Self(rawValue: "QR"), microQR = Self(rawValue: "MicroQR"), aztec = Self(rawValue: "Aztec"), pdf417 = Self(rawValue: "PDF417")
    public static let dataMatrix = Self(rawValue: "DataMatrix"), ean8 = Self(rawValue: "EAN8"), ean13 = Self(rawValue: "EAN13"), upce = Self(rawValue: "UPCE")
    public static let code39 = Self(rawValue: "Code39"), code93 = Self(rawValue: "Code93"), code128 = Self(rawValue: "Code128"), itf14 = Self(rawValue: "ITF14")
}
open class VNBarcodeObservation: VNRectangleObservation, @unchecked Sendable {
    public let symbology = VNBarcodeSymbology.qr
    public let payloadStringValue: String? = nil
}

// MARK: Requests

/// Swift lets no subclass narrow the type of an array it overrides, but it may hide one from a protocol.
open class _VNWork: NSObject, @unchecked Sendable { fileprivate(set) var isDone = false }
public protocol _VNFinding: _VNWork {}
extension _VNFinding {
    /// Empty once the request ran.
    public var results: [VNObservation]? { isDone ? [] : nil }
}
open class VNRequest: _VNWork, _VNFinding, @unchecked Sendable {
    public let completionHandler: VNRequestCompletionHandler?
    open var preferBackgroundProcessing = false
    open var usesCPUOnly = false
    open var revision = 1
    private var isCancelled = false

    public init(completionHandler: VNRequestCompletionHandler?) { self.completionHandler = completionHandler }
    public override convenience init() { self.init(completionHandler: nil) }
    open func cancel() { isCancelled = true }

    fileprivate func finish() {
        guard !isCancelled else { return }
        isDone = true
        completionHandler?(self, nil)
    }
}
open class VNImageBasedRequest: VNRequest, @unchecked Sendable {
    open var regionOfInterest = VNNormalizedIdentityRect
}

public enum VNRequestTextRecognitionLevel: Int, Sendable { case accurate, fast }
open class VNRecognizeTextRequest: VNImageBasedRequest, @unchecked Sendable {
    public var results: [VNRecognizedTextObservation]? { isDone ? [] : nil }
    open var recognitionLevel = VNRequestTextRecognitionLevel.accurate
    open var recognitionLanguages = ["en-US"]
    open var customWords: [String] = []
    open var usesLanguageCorrection = true
    open var automaticallyDetectsLanguage = false
    open var minimumTextHeight: Float = 0
    /// The host reads no language.
    open func supportedRecognitionLanguages() throws -> [String] { [] }
}
open class VNDetectRectanglesRequest: VNImageBasedRequest, @unchecked Sendable {
    public var results: [VNRectangleObservation]? { isDone ? [] : nil }
    open var minimumAspectRatio: Float = 0.5, maximumAspectRatio: Float = 1
    open var quadratureTolerance: Float = 30, minimumSize: Float = 0.2, minimumConfidence: VNConfidence = 0
    open var maximumObservations = 1
}
open class VNDetectDocumentSegmentationRequest: VNImageBasedRequest, @unchecked Sendable {
    public var results: [VNRectangleObservation]? { isDone ? [] : nil }
}
open class VNDetectFaceRectanglesRequest: VNImageBasedRequest, @unchecked Sendable {
    public var results: [VNFaceObservation]? { isDone ? [] : nil }
}
open class VNDetectBarcodesRequest: VNImageBasedRequest, @unchecked Sendable {
    public var results: [VNBarcodeObservation]? { isDone ? [] : nil }
    open var symbologies: [VNBarcodeSymbology] = []
}

/// Runs requests that find nothing. As on Apple, `perform` returns after the completion handlers.
open class VNImageRequestHandler: NSObject, @unchecked Sendable {
    public init(cgImage image: CGImage, options: [VNImageOption: Any] = [:]) {}
    public init(cvPixelBuffer pixelBuffer: CVPixelBuffer, options: [VNImageOption: Any] = [:]) {}
    public init(data imageData: Data, options: [VNImageOption: Any] = [:]) {}
    public init(url imageURL: URL, options: [VNImageOption: Any] = [:]) {}

    open func perform(_ requests: [VNRequest]) throws {
        for request in requests {
            let call = "Vision.\(type(of: request))"
            if Thread.isMainThread { MainActor.assumeIsolated { SideEffects.reached(call, "nothing looks at the picture, so it finds nothing") } } else {
                DispatchQueue.main.async { SideEffects.reached(call, "nothing looks at the picture, so it finds nothing") }
            }
            request.finish()
        }
    }
}
