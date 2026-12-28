@_exported import CoreGraphics
@_exported import CoreVideo
@_exported import ImageIO
@_exported import Foundation
@_exported import struct SwiftUI.CGAffineTransform

/// A color in sRGB, with the opacity apart.
public final class CIColor: NSObject, @unchecked Sendable {
    public let red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat

    public init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) { (self.red, self.green, self.blue, self.alpha) = (red, green, blue, alpha) }
    public convenience init(red: CGFloat, green: CGFloat, blue: CGFloat) { self.init(red: red, green: green, blue: blue, alpha: 1) }
    public convenience init?(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat, colorSpace: CGColorSpace) {
        self.init(red: red, green: green, blue: blue, alpha: alpha)
    }
    public convenience init?(red: CGFloat, green: CGFloat, blue: CGFloat, colorSpace: CGColorSpace) { self.init(red: red, green: green, blue: blue) }
    public convenience init(cgColor: CGColor) {
        let all = cgColor.components ?? [0, 1]
        if all.count == 2 { self.init(red: all[0], green: all[0], blue: all[0], alpha: all[1]) } else { self.init(red: all[0], green: all[1], blue: all[2], alpha: all[3]) }
    }
    /// From numbers with spaces between them.
    public convenience init(string representation: String) {
        let all = representation.split { " []".contains($0) }.compactMap { Double($0) }, parts = all + [0, 0, 0, 1].dropFirst(min(all.count, 4))
        self.init(red: parts[0], green: parts[1], blue: parts[2], alpha: parts[3])
    }

    public var numberOfComponents: Int { 4 }
    public var colorSpace: CGColorSpace { CGColorSpaceCreateDeviceRGB() }
    public var stringRepresentation: String { "\(red) \(green) \(blue) \(alpha)" }
    public override var description: String { stringRepresentation }
    public override func isEqual(_ object: Any?) -> Bool { (object as? CIColor)?.stringRepresentation == stringRepresentation }
    public override var hash: Int { stringRepresentation.hashValue }

    public static let black = CIColor(red: 0, green: 0, blue: 0), white = CIColor(red: 1, green: 1, blue: 1), gray = CIColor(red: 0.5, green: 0.5, blue: 0.5)
    public static let red = CIColor(red: 1, green: 0, blue: 0), green = CIColor(red: 0, green: 1, blue: 0), blue = CIColor(red: 0, green: 0, blue: 1)
    public static let cyan = CIColor(red: 0, green: 1, blue: 1), magenta = CIColor(red: 1, green: 0, blue: 1), yellow = CIColor(red: 1, green: 1, blue: 0)
    public static let clear = CIColor(red: 0, green: 0, blue: 0, alpha: 0)
}

public final class CIVector: NSObject, @unchecked Sendable {
    let values: [CGFloat]

    init(_ values: [CGFloat]) { self.values = values }
    public convenience init(values: UnsafePointer<CGFloat>, count: Int) { self.init((0..<count).map { values[$0] }) }
    public convenience init(x: CGFloat) { self.init([x]) }
    public convenience init(x: CGFloat, y: CGFloat) { self.init([x, y]) }
    public convenience init(x: CGFloat, y: CGFloat, z: CGFloat) { self.init([x, y, z]) }
    public convenience init(x: CGFloat, y: CGFloat, z: CGFloat, w: CGFloat) { self.init([x, y, z, w]) }
    public convenience init(cgPoint point: CGPoint) { self.init([point.x, point.y]) }
    public convenience init(cgRect rect: CGRect) { self.init([rect.minX, rect.minY, rect.width, rect.height]) }
    public convenience init(cgAffineTransform t: CGAffineTransform) { self.init([t.a, t.b, t.c, t.d, t.tx, t.ty]) }
    public convenience init(string representation: String) {
        self.init(representation.split { " []".contains($0) }.compactMap { Double($0) }.map { CGFloat($0) })
    }

    public var count: Int { values.count }
    public func value(at index: Int) -> CGFloat { values.indices.contains(index) ? values[index] : 0 }
    public var x: CGFloat { value(at: 0) }
    public var y: CGFloat { value(at: 1) }
    public var z: CGFloat { value(at: 2) }
    public var w: CGFloat { value(at: 3) }
    public var cgPointValue: CGPoint { CGPoint(x: x, y: y) }
    public var cgRectValue: CGRect { CGRect(x: x, y: y, width: z, height: w) }
    public var cgAffineTransformValue: CGAffineTransform { CGAffineTransform(a: x, b: y, c: z, d: w, tx: value(at: 4), ty: value(at: 5)) }
    public var stringRepresentation: String { "[" + values.map { "\($0)" }.joined(separator: " ") + "]" }
    public override var description: String { stringRepresentation }
    public override func isEqual(_ object: Any?) -> Bool { (object as? CIVector)?.values == values }
    public override var hash: Int { values.hashValue }
}

public struct CIFormat: RawRepresentable, Hashable, Sendable {
    public let rawValue: Int32
    public init(rawValue: Int32) { self.rawValue = rawValue }
    public static let ARGB8 = Self(rawValue: 265), BGRA8 = Self(rawValue: 266), ABGR8 = Self(rawValue: 267), RGBA8 = Self(rawValue: 264)
    public static let RGBAh = Self(rawValue: 2056), RGBAf = Self(rawValue: 2312), L8 = Self(rawValue: 259), R8 = Self(rawValue: 261), A8 = Self(rawValue: 257)
}
public struct CIImageOption: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let colorSpace = Self(rawValue: "CIImageColorSpace"), properties = Self(rawValue: "CIImageProperties")
    public static let applyOrientationProperty = Self(rawValue: "CIImageApplyOrientationProperty"), nearestSampling = Self(rawValue: "CIImageNearestSampling")
    public static let toneMapHDRtoSDR = Self(rawValue: "CIImageToneMapHDRtoSDR"), expandToHDR = Self(rawValue: "CIImageExpandToHDR")
    public static let auxiliaryDepth = Self(rawValue: "CIImageAuxiliaryDepth"), auxiliaryPortraitEffectsMatte = Self(rawValue: "CIImageAuxiliaryPortraitEffectsMatte")
}
public struct CIContextOption: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let workingColorSpace = Self(rawValue: "working_color_space"), outputColorSpace = Self(rawValue: "output_color_space")
    public static let workingFormat = Self(rawValue: "working_format"), useSoftwareRenderer = Self(rawValue: "software_renderer")
    public static let cacheIntermediates = Self(rawValue: "kCIContextCacheIntermediates"), priorityRequestLow = Self(rawValue: "low_priority")
    public static let highQualityDownsample = Self(rawValue: "high_quality_downsample"), outputPremultiplied = Self(rawValue: "output_premultiplied")
    public static let allowLowPower = Self(rawValue: "kCIContextAllowLowPower"), name = Self(rawValue: "kCIContextName")
}
public struct CIImageRepresentationOption: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
}
