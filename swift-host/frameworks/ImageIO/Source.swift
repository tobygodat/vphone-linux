@_exported import Foundation
@_exported import CoreGraphics
@_spi(Resources) import CoreGraphics
@_spi(Resources) import SwiftUI
@_spi(Resources) import UIKit

// Core Foundation's names for what Foundation has. Linux has no toll-free bridging.
public typealias CFString = String
public typealias CFData = Data
public typealias CFMutableData = NSMutableData
public typealias CFURL = URL
public typealias CFDictionary = [AnyHashable: Any]

public let kCGImageSourceShouldCache: CFString = "kCGImageSourceShouldCache"
public let kCGImageSourceShouldCacheImmediately: CFString = "kCGImageSourceShouldCacheImmediately"
public let kCGImageSourceTypeIdentifierHint: CFString = "kCGImageSourceTypeIdentifierHint"
public let kCGImageSourceCreateThumbnailFromImageAlways: CFString = "kCGImageSourceCreateThumbnailFromImageAlways"
public let kCGImageSourceCreateThumbnailFromImageIfAbsent: CFString = "kCGImageSourceCreateThumbnailFromImageIfAbsent"
public let kCGImageSourceCreateThumbnailWithTransform: CFString = "kCGImageSourceCreateThumbnailWithTransform"
public let kCGImageSourceThumbnailMaxPixelSize: CFString = "kCGImageSourceThumbnailMaxPixelSize"
/// Every quality writes the same bytes.
public let kCGImageDestinationLossyCompressionQuality: CFString = "kCGImageDestinationLossyCompressionQuality"
public let kCGImagePropertyPixelWidth: CFString = "PixelWidth"
public let kCGImagePropertyPixelHeight: CFString = "PixelHeight"
public let kCGImageSourceSubsampleFactor: CFString = "kCGImageSourceSubsampleFactor"
/// A `UInt32`, the raw value of a `CGImagePropertyOrientation`.
public let kCGImagePropertyOrientation: CFString = "Orientation"
public let kCGImagePropertyPNGDictionary: CFString = "{PNG}"
public let kCGImagePropertyHEICSDictionary: CFString = "{HEICS}"
public let kCGImagePropertyGIFDictionary: CFString = "{GIF}"
public let kCGImagePropertyGIFDelayTime: CFString = "DelayTime"
public let kCGImagePropertyGIFUnclampedDelayTime: CFString = "UnclampedDelayTime"

/// The one picture in PNG or JPEG data, or nothing in other data.
public final class CGImageSource: @unchecked Sendable {
    fileprivate(set) var picture: UIImage?
    fileprivate(set) var status: CGImageSourceStatus
    init() { status = .statusReadingHeader }
    init(_ data: Data) {
        picture = UIImage(data: data)
        status = picture == nil ? .statusUnknownType : .statusComplete
    }
}

public enum CGImageSourceStatus: Int32, Sendable {
    case statusUnexpectedEOF = -5, statusInvalidData, statusUnknownType, statusReadingHeader, statusIncomplete, statusComplete
}

/// How the picture is turned, as its file says it.
public enum CGImagePropertyOrientation: UInt32, Sendable {
    case up = 1, upMirrored, down, downMirrored, leftMirrored, right, rightMirrored, left

    init(_ orientation: UIImage.Orientation) {
        self = switch orientation {
        case .up: .up
        case .upMirrored: .upMirrored
        case .down: .down
        case .downMirrored: .downMirrored
        case .left: .left
        case .leftMirrored: .leftMirrored
        case .right: .right
        case .rightMirrored: .rightMirrored
        }
    }
}

/// The bytes of a file or of data.
public final class CGDataProvider: Sendable {
    public let data: CFData?
    public init?(data: CFData) { self.data = data }
    public init?(url: CFURL) {
        guard let data = try? Data(contentsOf: url) else { return nil }
        self.data = data
    }
}

/// A source that gets its data later. Each update holds all the data so far, and a picture shows once it is whole.
public func CGImageSourceCreateIncremental(_ options: CFDictionary?) -> CGImageSource { CGImageSource() }
public func CGImageSourceUpdateData(_ source: CGImageSource, _ data: CFData, _ final: Bool) {
    guard final else { return }
    let whole = CGImageSource(data)
    (source.picture, source.status) = (whole.picture, whole.status)
}
public func CGImageSourceUpdateDataProvider(_ source: CGImageSource, _ provider: CGDataProvider, _ final: Bool) {
    if let data = provider.data { CGImageSourceUpdateData(source, data, final) }
}
public func CGImageSourceGetStatus(_ source: CGImageSource) -> CGImageSourceStatus { source.status }
public func CGImageSourceGetStatusAtIndex(_ source: CGImageSource, _ index: Int) -> CGImageSourceStatus { source.status }
/// What holds for all pictures of the file. The host reads nothing of that.
public func CGImageSourceCopyProperties(_ source: CGImageSource, _ options: CFDictionary?) -> CFDictionary? {
    source.picture == nil ? nil : [:]
}

public func CGImageSourceCreateWithData(_ data: CFData, _ options: CFDictionary?) -> CGImageSource? { CGImageSource(data) }
public func CGImageSourceCreateWithURL(_ url: URL, _ options: CFDictionary?) -> CGImageSource? {
    (try? Data(contentsOf: url)).map(CGImageSource.init)
}
public func CGImageSourceGetCount(_ source: CGImageSource) -> Int { source.picture == nil ? 0 : 1 }

public func CGImageSourceCreateImageAtIndex(_ source: CGImageSource, _ index: Int, _ options: CFDictionary?) -> CGImage? {
    index == 0 ? source.picture?.cgImage : nil
}

public func CGImageSourceCopyPropertiesAtIndex(_ source: CGImageSource, _ index: Int, _ options: CFDictionary?) -> CFDictionary? {
    guard index == 0, let picture = source.picture, let image = picture.cgImage else { return nil }
    return [kCGImagePropertyPixelWidth: image.width, kCGImagePropertyPixelHeight: image.height,
            kCGImagePropertyOrientation: CGImagePropertyOrientation(picture.imageOrientation).rawValue]
}

/// The whole picture with the size of a thumbnail. It is drawn small, so it looks the same.
public func CGImageSourceCreateThumbnailAtIndex(_ source: CGImageSource, _ index: Int, _ options: CFDictionary?) -> CGImage? {
    guard index == 0, let picture = source.picture, let image = picture.cgImage else { return nil }
    let turned = picture.imageOrientation != .up && options?[kCGImageSourceCreateThumbnailWithTransform] as? Bool == true
    let (width, height) = turned ? (Int(picture.size.width), Int(picture.size.height)) : (image.width, image.height)
    let limit: Double? = switch options?[kCGImageSourceThumbnailMaxPixelSize] {
    case let value as CGFloat: Double(value)
    case let value as Double: value
    case let value as Int: Double(value)
    default: nil
    }
    guard let limit, limit > 0, Double(max(width, height)) > limit else { return CGImage(data: image.data, width: width, height: height) }
    let part = limit / Double(max(width, height))
    return CGImage(data: image.data, width: max(1, Int((Double(width) * part).rounded())), height: max(1, Int((Double(height) * part).rounded())))
}

public func CGImageSourceGetType(_ source: CGImageSource) -> CFString? { source.picture?.cgImage.map { type(of: $0.data) } }

private func type(of data: Data) -> CFString { data.first == 0x89 ? "public.png" : "public.jpeg" }

/// Writes a picture's own bytes. The host cannot make a file of another kind, or one with several pictures.
public final class CGImageDestination {
    let type: CFString, write: (Data) -> Bool
    var images: [CGImage] = []
    init(_ type: CFString, write: @escaping (Data) -> Bool) { (self.type, self.write) = (type, write) }
}

public func CGImageDestinationCreateWithData(_ data: CFMutableData, _ type: CFString, _ count: Int, _ options: CFDictionary?) -> CGImageDestination? {
    CGImageDestination(type) { data.append($0); return true }
}
public func CGImageDestinationCreateWithURL(_ url: CFURL, _ type: CFString, _ count: Int, _ options: CFDictionary?) -> CGImageDestination? {
    CGImageDestination(type) { (try? $0.write(to: url)) != nil }
}
public func CGImageDestinationAddImage(_ destination: CGImageDestination, _ image: CGImage, _ properties: CFDictionary?) {
    destination.images.append(image)
}
public func CGImageDestinationFinalize(_ destination: CGImageDestination) -> Bool {
    guard destination.images.count == 1, let image = destination.images.first else {
        reached("CGImageDestinationFinalize", "the host can only write a file with one picture")
        return false
    }
    if image.data.first == UInt8(ascii: "<") {
        reached("CGImageDestinationFinalize", "the bytes are a drawing that only this host can read, not a picture file")
    } else if type(of: image.data) != destination.type {
        reached("CGImageDestinationFinalize", "the host can only write a picture as the PNG or JPEG file it came from")
        return false
    }
    return destination.write(image.data)
}

private func reached(_ call: String, _ note: String) {
    if Thread.isMainThread { MainActor.assumeIsolated { SideEffects.reached(call, note) } }
    else { Task { @MainActor in SideEffects.reached(call, note) } }
}
