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
public let kCGImagePropertyPixelWidth: CFString = "PixelWidth"
public let kCGImagePropertyPixelHeight: CFString = "PixelHeight"
public let kCGImagePropertyGIFDictionary: CFString = "{GIF}"
public let kCGImagePropertyGIFDelayTime: CFString = "DelayTime"
public let kCGImagePropertyGIFUnclampedDelayTime: CFString = "UnclampedDelayTime"

public let kUTTypeGIF: CFString = "com.compuserve.gif"
public let kUTTypeJPEG: CFString = "public.jpeg"
public let kUTTypePNG: CFString = "public.png"

/// The one picture in PNG or JPEG data, or nothing in other data.
public final class CGImageSource: @unchecked Sendable {
    let picture: UIImage?
    init(_ data: Data) { picture = UIImage(data: data) }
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
    guard index == 0, let image = source.picture?.cgImage else { return nil }
    return [kCGImagePropertyPixelWidth: image.width, kCGImagePropertyPixelHeight: image.height]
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

private func type(of data: Data) -> CFString { data.first == 0x89 ? kUTTypePNG : kUTTypeJPEG }

/// Writes a picture's own bytes. The host cannot make a file of another kind, or one with several pictures.
public final class CGImageDestination {
    let data: NSMutableData, type: CFString
    var images: [CGImage] = []
    init(_ data: NSMutableData, _ type: CFString) { (self.data, self.type) = (data, type) }
}

public func CGImageDestinationCreateWithData(_ data: CFMutableData, _ type: CFString, _ count: Int, _ options: CFDictionary?) -> CGImageDestination? {
    CGImageDestination(data, type)
}
public func CGImageDestinationAddImage(_ destination: CGImageDestination, _ image: CGImage, _ properties: CFDictionary?) {
    destination.images.append(image)
}
public func CGImageDestinationFinalize(_ destination: CGImageDestination) -> Bool {
    guard destination.images.count == 1, let image = destination.images.first, type(of: image.data) == destination.type else {
        reached("CGImageDestinationFinalize", "the host can only write a picture as the PNG or JPEG file it came from")
        return false
    }
    destination.data.append(image.data)
    return true
}

private func reached(_ call: String, _ note: String) {
    if Thread.isMainThread { MainActor.assumeIsolated { SideEffects.reached(call, note) } }
    else { Task { @MainActor in SideEffects.reached(call, note) } }
}
