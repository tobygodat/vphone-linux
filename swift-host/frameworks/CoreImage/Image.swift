@_spi(Resources) import CoreGraphics
import struct SwiftUI.CGAffineTransform
import UIKit

/// A picture and what is to be done with it, counted in pixels from the bottom left. A `CIContext` carries it out.
public final class CIImage: NSObject, @unchecked Sendable {
    let recipe: Recipe
    public let extent: CGRect
    public let properties: [String: Any] = [:]
    public private(set) var pixelBuffer: CVPixelBuffer?

    init(_ recipe: Recipe) {
        let extent = recipe.extent
        (self.recipe, self.extent) = (recipe, extent)
    }

    public convenience init(cgImage: CGImage) { self.init(.picture(cgImage)) }
    public convenience init(cgImage: CGImage, options: [CIImageOption: Any]?) { self.init(cgImage: cgImage) }
    public convenience init(color: CIColor) { self.init(.color(color)) }
    /// Nil for bytes that the host can't read as a picture.
    public convenience init?(data: Data) { self.init(data: data, options: nil) }
    public convenience init?(data: Data, options: [CIImageOption: Any]?) {
        guard let picture = UIImage(data: data), let image = picture.cgImage else { return nil }
        self.init(CIImage(cgImage: image).turned(picture.imageOrientation, if: options?[.applyOrientationProperty] as? Bool == true).recipe)
    }
    public convenience init?(contentsOf url: URL) { self.init(contentsOf: url, options: nil) }
    public convenience init?(contentsOf url: URL, options: [CIImageOption: Any]?) {
        guard let data = try? Data(contentsOf: url) else { return nil }
        self.init(data: data, options: options)
    }
    /// Nil for a symbol.
    public convenience init?(image: UIImage) { self.init(image: image, options: nil) }
    public convenience init?(image: UIImage, options: [CIImageOption: Any]?) {
        guard let picture = image.cgImage else { return nil }
        self.init(cgImage: picture)
    }
    /// The pixels as they are now.
    public convenience init(cvPixelBuffer: CVPixelBuffer) { self.init(cvPixelBuffer: cvPixelBuffer, options: nil) }
    public convenience init(cvPixelBuffer: CVPixelBuffer, options: [CIImageOption: Any]?) {
        self.init(Bitmap(cvPixelBuffer).map { .pixels($0) } ?? .empty)
        pixelBuffer = cvPixelBuffer
    }
    public convenience init(cvImageBuffer: CVImageBuffer) { self.init(cvPixelBuffer: cvImageBuffer) }
    /// Rows of pixels from the top.
    public convenience init(bitmapData data: Data, bytesPerRow: Int, size: CGSize, format: CIFormat, colorSpace: CGColorSpace?) {
        var bitmap: Bitmap?
        if let order = format.order, data.count >= bytesPerRow * Int(size.height), bytesPerRow >= Int(size.width) * order.size {
            bitmap = data.withUnsafeBytes { Bitmap($0.baseAddress!, Int(size.width), Int(size.height), bytesPerRow, order) }
        } else { reached("CIImage(bitmapData:)", "there is no picture, because the host can't read this format") }
        self.init(bitmap.map { .pixels($0) } ?? .empty)
    }

    public class func empty() -> CIImage { CIImage(.empty) }
    public static let black = CIImage(color: .black), white = CIImage(color: .white), gray = CIImage(color: .gray), clear = CIImage(color: .clear)
    public static let red = CIImage(color: .red), green = CIImage(color: .green), blue = CIImage(color: .blue)
    public static let cyan = CIImage(color: .cyan), magenta = CIImage(color: .magenta), yellow = CIImage(color: .yellow)

    public var cgImage: CGImage? { if case .picture(let picture) = recipe { picture } else { nil } }
    public var url: URL? { nil }
    public var colorSpace: CGColorSpace? { CGColorSpaceCreateDeviceRGB() }

    public func transformed(by matrix: CGAffineTransform) -> CIImage { matrix.isIdentity ? self : CIImage(.transform(matrix, recipe)) }
    public func transformed(by matrix: CGAffineTransform, highQualityDownsample: Bool) -> CIImage { transformed(by: matrix) }
    /// Apple's resampling covers whole pixels: the scaled picture grows to the next one.
    func scaledToPixels(_ x: Double, _ y: Double) -> CIImage {
        let from = extent, near = 0.001
        guard !from.isEmpty, !from.isInfinite, x > 0, y > 0 else { return transformed(by: CGAffineTransform(scaleX: x, y: y)) }
        let (left, bottom) = ((from.minX * x + near).rounded(.down), (from.minY * y + near).rounded(.down))
        let (right, top) = ((from.maxX * x - near).rounded(.up), (from.maxY * y - near).rounded(.up))
        let (a, d) = ((right - left) / from.width, (top - bottom) / from.height)
        return transformed(by: CGAffineTransform(a: a, b: 0, c: 0, d: d, tx: left - from.minX * a, ty: bottom - from.minY * d))
    }
    public func cropped(to rect: CGRect) -> CIImage { CIImage(.crop(rect.standardized, recipe)) }
    public func clampedToExtent() -> CIImage { CIImage(.clamped(recipe)) }
    public func clamped(to rect: CGRect) -> CIImage { cropped(to: rect).clampedToExtent() }
    public func composited(over dest: CIImage) -> CIImage { CIImage(.blend(.over, recipe, dest.recipe)) }
    public func applyingGaussianBlur(sigma: Double) -> CIImage { sigma > 0 ? CIImage(.blur(sigma, recipe)) : self }
    public func premultiplyingAlpha() -> CIImage { self }
    public func unpremultiplyingAlpha() -> CIImage { self }
    public func settingAlphaOne(in extent: CGRect) -> CIImage { composited(over: CIImage.black).cropped(to: extent) }
    public func settingProperties(_ properties: [AnyHashable: Any]) -> CIImage { self }
    public func samplingNearest() -> CIImage { self }
    public func samplingLinear() -> CIImage { self }
    public func insertingIntermediate() -> CIImage { self }

    public func applyingFilter(_ filterName: String, parameters params: [String: Any]) -> CIImage {
        guard let filter = CIFilter(name: filterName) else { return .empty() }
        filter.setValue(self, forKey: kCIInputImageKey)
        for (key, value) in params { filter.setValue(value, forKey: key) }
        return filter.outputImage ?? .empty()
    }
    public func applyingFilter(_ filterName: String) -> CIImage { applyingFilter(filterName, parameters: [:]) }

    /// Turned as Exif counts, with its corner at zero.
    public func oriented(forExifOrientation orientation: Int32) -> CIImage {
        let (w, h) = (extent.width, extent.height)
        let turn: CGAffineTransform? = switch orientation {
        case 2: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: w, ty: 0)
        case 3: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: w, ty: h)
        case 4: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: h)
        case 5: CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: h, ty: w)
        case 6: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: w)
        case 7: CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)
        case 8: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: h, ty: 0)
        default: nil
        }
        guard let turn, extent.isFinite else { return self }
        return transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY).concatenating(turn))
    }
    public func oriented(_ orientation: CGImagePropertyOrientation) -> CIImage { oriented(forExifOrientation: Int32(orientation.rawValue)) }

    func turned(_ orientation: UIImage.Orientation, if applies: Bool) -> CIImage {
        let order: [UIImage.Orientation] = [.up, .upMirrored, .down, .downMirrored, .leftMirrored, .right, .rightMirrored, .left]
        return applies ? oriented(forExifOrientation: Int32((order.firstIndex(of: orientation) ?? 0) + 1)) : self
    }

    public override var description: String { "<CIImage: extent \(extent)>" }
}

extension UIImage {
    public convenience init(ciImage: CIImage) { self.init(ciImage: ciImage, scale: 1, orientation: .up) }
    public convenience init(ciImage: CIImage, scale: CGFloat, orientation: Orientation) {
        guard let picture = CIContext().createCGImage(ciImage, from: ciImage.extent) else { self.init(); return }
        self.init(cgImage: picture, scale: scale, orientation: orientation)
    }
    /// Pictures are kept as the host draws them, never as a recipe.
    public var ciImage: CIImage? { nil }
}

// MARK: Pixels in memory

/// Where a pixel's bytes for red, green, blue and opacity are.
struct ByteOrder {
    var red: Int, green: Int, blue: Int, alpha: Int?, size: Int
    static let bgra = ByteOrder(red: 2, green: 1, blue: 0, alpha: 3, size: 4), rgba = ByteOrder(red: 0, green: 1, blue: 2, alpha: 3, size: 4)
    static let argb = ByteOrder(red: 1, green: 2, blue: 3, alpha: 0, size: 4), abgr = ByteOrder(red: 3, green: 2, blue: 1, alpha: 0, size: 4)
    static let rgb = ByteOrder(red: 0, green: 1, blue: 2, alpha: nil, size: 3), gray = ByteOrder(red: 0, green: 0, blue: 0, alpha: nil, size: 1)
}
extension CIFormat {
    var order: ByteOrder? {
        switch self {
        case .BGRA8: .bgra
        case .RGBA8: .rgba
        case .ARGB8: .argb
        case .ABGR8: .abgr
        case .L8, .R8: .gray
        default: nil
        }
    }
}
func order(_ buffer: CVPixelBuffer) -> ByteOrder? {
    switch CVPixelBufferGetPixelFormatType(buffer) {
    case kCVPixelFormatType_32BGRA: .bgra
    case kCVPixelFormatType_32RGBA: .rgba
    case kCVPixelFormatType_32ARGB: .argb
    case kCVPixelFormatType_32ABGR: .abgr
    case kCVPixelFormatType_24RGB: .rgb
    case kCVPixelFormatType_OneComponent8: .gray
    default: nil
    }
}

extension Bitmap {
    /// Colors in memory are multiplied by the opacity.
    init(_ start: UnsafeRawPointer, _ width: Int, _ height: Int, _ rowBytes: Int, _ order: ByteOrder) {
        var values = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let pixel = start + y * rowBytes + x * order.size, at = (y * width + x) * 4
                func value(_ offset: Int) -> UInt8 { pixel.load(fromByteOffset: offset, as: UInt8.self) }
                let alpha = order.alpha.map(value) ?? 255
                for (channel, offset) in [order.red, order.green, order.blue].enumerated() {
                    values[at + channel] = alpha == 255 || alpha == 0 ? value(offset) : UInt8(min(255, Int(value(offset)) * 255 / Int(alpha)))
                }
                values[at + 3] = alpha
            }
        }
        self.init(width: width, height: height, values: values)
    }
    init?(_ buffer: CVPixelBuffer) {
        let (width, height) = (CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer)), start = CVPixelBufferGetBaseAddress(buffer)!
        if let order = order(buffer) {
            self.init(start, width, height, CVPixelBufferGetBytesPerRow(buffer), order)
            return
        }
        // A film's picture: brightness, and two numbers for the color of every four pixels.
        let isFull = CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        guard let colors = CVPixelBufferGetBaseAddressOfPlane(buffer, 1) else { return nil }
        let (rows, colorRows) = (CVPixelBufferGetBytesPerRowOfPlane(buffer, 0), CVPixelBufferGetBytesPerRowOfPlane(buffer, 1))
        var values = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                var light = Double(start.load(fromByteOffset: y * rows + x, as: UInt8.self))
                var cb = Double(colors.load(fromByteOffset: y / 2 * colorRows + x / 2 * 2, as: UInt8.self)) - 128
                var cr = Double(colors.load(fromByteOffset: y / 2 * colorRows + x / 2 * 2 + 1, as: UInt8.self)) - 128
                if !isFull { (light, cb, cr) = ((light - 16) * 255 / 219, cb * 255 / 224, cr * 255 / 224) }
                let all = [light + 1.5748 * cr, light - 0.1873 * cb - 0.4681 * cr, light + 1.8556 * cb]
                for channel in 0..<3 { values[(y * width + x) * 4 + channel] = UInt8(min(max(all[channel].rounded(), 0), 255)) }
            }
        }
        self.init(width: width, height: height, values: values)
    }

    func write(to start: UnsafeMutableRawPointer, _ rowBytes: Int, _ order: ByteOrder) {
        for y in 0..<height {
            for x in 0..<width {
                let pixel = start + y * rowBytes + x * order.size, at = (y * width + x) * 4, alpha = Int(values[at + 3])
                if order.size == 1 {
                    let light = (0..<3).reduce(0.0) { $0 + toLight(Double(values[at + $1]) / 255) * brightness[$1] }
                    pixel.storeBytes(of: UInt8((encoded(light) * Double(alpha)).rounded()), as: UInt8.self)
                    continue
                }
                for (channel, offset) in [order.red, order.green, order.blue].enumerated() {
                    pixel.storeBytes(of: UInt8((Int(values[at + channel]) * alpha + 127) / 255), toByteOffset: offset, as: UInt8.self)
                }
                if let offset = order.alpha { pixel.storeBytes(of: UInt8(alpha), toByteOffset: offset, as: UInt8.self) }
            }
        }
    }
}
