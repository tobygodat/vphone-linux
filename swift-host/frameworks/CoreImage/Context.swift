@_spi(Resources) import CoreGraphics

public final class CIContext: NSObject, @unchecked Sendable {
    public override init() {}
    public init(options: [CIContextOption: Any]?) {}
    public init(cgContext: CGContext, options: [CIContextOption: Any]?) {}

    public var workingColorSpace: CGColorSpace? { CGColorSpaceCreateDeviceRGB() }
    public var workingFormat: CIFormat { .RGBAh }
    public func inputImageMaximumSize() -> CGSize { CGSize(width: 16384, height: 16384) }
    public func outputImageMaximumSize() -> CGSize { CGSize(width: 16384, height: 16384) }
    public func clearCaches() {}
    public func reclaimResources() {}

    /// Below this many pixels, a picture whose colors are all known becomes a PNG.
    private static let most = 300_000.0
    /// A code of a few pixels is shown much larger. An SVG picture keeps its edges sharp.
    private static let small = 200.0

    /// Nil if the rectangle is empty or has no end.
    public func createCGImage(_ image: CIImage, from fromRect: CGRect) -> CGImage? {
        let rect = fromRect.standardized
        guard rect.isFinite else { return nil }
        let area = rect.integral
        guard area.width >= 1, area.height >= 1, area.width <= 32768, area.height <= 32768 else { return nil }
        let (width, height) = (Int(area.width), Int(area.height))
        if case .picture(let picture) = image.recipe, area == image.extent { return picture }
        if area.width * area.height <= Self.most, var bitmap = image.recipe.bitmap(in: area) {
            guard max(area.width, area.height) < Self.small else { return CGImage(data: bitmap.png, width: width, height: height) }
            bitmap.isSharp = true
            return CGImage(data: Drawing.picture(.pixels(bitmap), in: CGRect(x: 0, y: 0, width: width, height: height)), width: width, height: height)
        }
        return CGImage(data: Drawing.picture(image.recipe, in: area), width: width, height: height)
    }
    public func createCGImage(_ image: CIImage, from fromRect: CGRect, format: CIFormat, colorSpace: CGColorSpace?) -> CGImage? {
        createCGImage(image, from: fromRect)
    }
    public func createCGImage(_ image: CIImage, from fromRect: CGRect, format: CIFormat, colorSpace: CGColorSpace?, deferred: Bool) -> CGImage? {
        createCGImage(image, from: fromRect)
    }

    private func pixels(_ image: CIImage, _ bounds: CGRect, _ order: ByteOrder?, _ call: String) -> Bitmap? {
        guard bounds.isFinite else { return nil }
        guard order != nil else { reached(call, "nothing is written, because the host doesn't know this format"); return nil }
        let bitmap = image.recipe.bitmap(in: bounds.integral)
        if bitmap == nil { reached(call, "nothing is written, because the host reads no pixels from a picture file or a blur") }
        return bitmap
    }
    /// Writes real pixels if the picture is made of colors, gradients, codes and pixel buffers.
    public func render(_ image: CIImage, toBitmap data: UnsafeMutableRawPointer, rowBytes: Int, bounds: CGRect, format: CIFormat, colorSpace: CGColorSpace?) {
        guard let bitmap = pixels(image, bounds, format.order, "CIContext.render(toBitmap:)") else { return }
        bitmap.write(to: data, rowBytes, format.order!)
    }
    public func render(_ image: CIImage, to buffer: CVPixelBuffer) {
        render(image, to: buffer, bounds: CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer)), colorSpace: nil)
    }
    public func render(_ image: CIImage, to buffer: CVPixelBuffer, bounds: CGRect, colorSpace: CGColorSpace?) {
        let room = CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer)), order = order(buffer)
        guard let bitmap = pixels(image, bounds.intersection(room), order, "CIContext.render(to:)"), let start = CVPixelBufferGetBaseAddress(buffer) else { return }
        let top = CVPixelBufferGetHeight(buffer) - Int(bounds.intersection(room).integral.maxY), left = Int(bounds.intersection(room).integral.minX)
        bitmap.write(to: start + top * CVPixelBufferGetBytesPerRow(buffer) + left * order!.size, CVPixelBufferGetBytesPerRow(buffer), order!)
    }
    public func draw(_ image: CIImage, in inRect: CGRect, from fromRect: CGRect) {
        reached("CIContext.draw", "nothing is drawn, because the context has no screen of its own")
    }

    /// A PNG file if all pixels are known, or nil.
    public func pngRepresentation(of image: CIImage, format: CIFormat, colorSpace: CGColorSpace, options: [CIImageRepresentationOption: Any] = [:]) -> Data? {
        file(image, "pngRepresentation", 0x89)
    }
    /// The bytes of an unchanged JPEG picture, or nil.
    public func jpegRepresentation(of image: CIImage, colorSpace: CGColorSpace, options: [CIImageRepresentationOption: Any] = [:]) -> Data? {
        file(image, "jpegRepresentation", 0xff)
    }
    public func heifRepresentation(of image: CIImage, format: CIFormat, colorSpace: CGColorSpace, options: [CIImageRepresentationOption: Any] = [:]) -> Data? {
        file(image, "heifRepresentation", 0)
    }
    private func file(_ image: CIImage, _ call: String, _ first: UInt8) -> Data? {
        if case .picture(let picture) = image.recipe, picture.data.first == first { return picture.data }
        if first == 0x89, image.extent.isFinite, !image.extent.isEmpty, let bitmap = image.recipe.bitmap(in: image.extent.integral) { return bitmap.png }
        reached("CIContext.\(call)", "it is nil, because the host can't write such a file")
        return nil
    }
}

// MARK: What finds or computes things in pictures

public let CIDetectorTypeFace = "CIDetectorTypeFace", CIDetectorTypeRectangle = "CIDetectorTypeRectangle", CIDetectorTypeQRCode = "CIDetectorTypeQRCode"
public let CIDetectorTypeText = "CIDetectorTypeText", CIDetectorAccuracy = "CIDetectorAccuracy", CIDetectorAccuracyLow = "CIDetectorAccuracyLow"
public let CIDetectorAccuracyHigh = "CIDetectorAccuracyHigh", CIDetectorTracking = "CIDetectorTracking", CIDetectorMinFeatureSize = "CIDetectorMinFeatureSize"
public let CIDetectorImageOrientation = "CIDetectorImageOrientation", CIDetectorSmile = "CIDetectorSmile", CIDetectorEyeBlink = "CIDetectorEyeBlink"
public let CIDetectorAspectRatio = "CIDetectorAspectRatio"

open class CIFeature: NSObject, @unchecked Sendable {
    public let type = "", bounds = CGRect.zero
    override init() {}
}
open class CIFaceFeature: CIFeature, @unchecked Sendable {
    public let hasLeftEyePosition = false, hasRightEyePosition = false, hasMouthPosition = false, hasSmile = false, leftEyeClosed = false, rightEyeClosed = false
    public let leftEyePosition = CGPoint.zero, rightEyePosition = CGPoint.zero, mouthPosition = CGPoint.zero
}
open class CIRectangleFeature: CIFeature, @unchecked Sendable {
    public let topLeft = CGPoint.zero, topRight = CGPoint.zero, bottomLeft = CGPoint.zero, bottomRight = CGPoint.zero
}
open class CIQRCodeFeature: CIFeature, @unchecked Sendable {
    public let topLeft = CGPoint.zero, topRight = CGPoint.zero, bottomLeft = CGPoint.zero, bottomRight = CGPoint.zero
    public let messageString: String? = nil
}
open class CIDetector: NSObject, @unchecked Sendable {
    public init?(ofType type: String, context: CIContext?, options: [String: Any]? = nil) {}
    open func features(in image: CIImage) -> [CIFeature] { features(in: image, options: nil) }
    open func features(in image: CIImage, options: [String: Any]?) -> [CIFeature] {
        reached("CIDetector.features", "nothing looks at the picture, so nothing is found")
        return []
    }
}

open class CIKernel: NSObject, @unchecked Sendable {
    /// Always nil: the host has nothing that could run a kernel.
    public init?(source string: String) {
        reached("CIKernel", "it is nil, because the host runs no kernels")
        return nil
    }
    public init(functionName name: String, fromMetalLibraryData data: Data) throws {
        reached("CIKernel", "it fails, because the host runs no kernels")
        throw CocoaError(.featureUnsupported)
    }
    public typealias ROICallback = (Int32, CGRect) -> CGRect
    open func apply(extent: CGRect, roiCallback callback: @escaping ROICallback, arguments args: [Any]?) -> CIImage? { nil }
}
open class CIColorKernel: CIKernel, @unchecked Sendable {
    open func apply(extent: CGRect, arguments args: [Any]?) -> CIImage? { nil }
}
open class CIWarpKernel: CIKernel, @unchecked Sendable {
    open func apply(extent: CGRect, roiCallback callback: @escaping ROICallback, image: CIImage, arguments args: [Any]?) -> CIImage? { nil }
}
