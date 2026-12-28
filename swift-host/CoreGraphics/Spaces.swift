import Foundation

/// Core Foundation's name for an array. Linux has no toll-free bridging.
public typealias CFArray = [Any]

/// Everything is drawn in sRGB. A space only says how many numbers its colors have.
public final class CGColorSpace: Hashable, @unchecked Sendable {
    public static let sRGB = "kCGColorSpaceSRGB", extendedSRGB = "kCGColorSpaceExtendedSRGB", linearSRGB = "kCGColorSpaceLinearSRGB"
    public static let displayP3 = "kCGColorSpaceDisplayP3", genericGrayGamma2_2 = "kCGColorSpaceGenericGrayGamma2_2"
    public let name: String?
    public let numberOfComponents: Int
    init(name: String?, count: Int) { (self.name, numberOfComponents) = (name, count) }
    public convenience init?(name: String) { self.init(name: name, count: name.contains("Gray") ? 1 : 3) }
    public static func == (a: CGColorSpace, b: CGColorSpace) -> Bool { a.name == b.name && a.numberOfComponents == b.numberOfComponents }
    public func hash(into hasher: inout Hasher) { hasher.combine(name) }
}
public func CGColorSpaceCreateDeviceRGB() -> CGColorSpace { CGColorSpace(name: "kCGColorSpaceDeviceRGB", count: 3) }
public func CGColorSpaceCreateDeviceGray() -> CGColorSpace { CGColorSpace(name: "kCGColorSpaceDeviceGray", count: 1) }

extension CGColor {
    public convenience init?(colorSpace: CGColorSpace, components: UnsafePointer<CGFloat>) {
        if colorSpace.numberOfComponents == 1 { self.init(gray: components[0], alpha: components[1]) } else {
            self.init(red: components[0], green: components[1], blue: components[2], alpha: components[3])
        }
    }
}

public enum CGImageAlphaInfo: UInt32, Sendable {
    case none, premultipliedLast, premultipliedFirst, last, first, noneSkipLast, noneSkipFirst, alphaOnly
}
public struct CGBitmapInfo: OptionSet, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let alphaInfoMask = Self(rawValue: 0x1f), floatInfoMask = Self(rawValue: 0xf00), floatComponents = Self(rawValue: 0x100)
    public static let byteOrderMask = Self(rawValue: 0x7000), byteOrder16Little = Self(rawValue: 0x1000), byteOrder32Little = Self(rawValue: 0x2000)
    public static let byteOrder16Big = Self(rawValue: 0x3000), byteOrder32Big = Self(rawValue: 0x4000)
}

/// Colors and where they are between a gradient's ends, from 0 to 1.
public final class CGGradient: @unchecked Sendable {
    let stops: [(color: CGColor, place: Double)]
    public init?(colorsSpace: CGColorSpace?, colors: CFArray, locations: UnsafePointer<CGFloat>?) {
        let colors = colors.compactMap { $0 as? CGColor }
        guard !colors.isEmpty else { return nil }
        let last = Double(max(1, colors.count - 1))
        stops = colors.indices.map { i in
            let place = if let locations { Double(locations[i]) } else { Double(i) / last }
            return (colors[i], place)
        }
    }
    public convenience init?(colorSpace: CGColorSpace, colorComponents: UnsafePointer<CGFloat>, locations: UnsafePointer<CGFloat>?, count: Int) {
        let size = colorSpace.numberOfComponents + 1
        self.init(colorsSpace: colorSpace, colors: (0..<count).compactMap { CGColor(colorSpace: colorSpace, components: colorComponents + $0 * size) }, locations: locations)
    }
}

public struct CGGradientDrawingOptions: OptionSet, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let drawsBeforeStartLocation = Self(rawValue: 1), drawsAfterEndLocation = Self(rawValue: 2)
}
public enum CGPathDrawingMode: Int32, Sendable { case fill, eoFill, stroke, fillStroke, eoFillStroke }
public enum CGInterpolationQuality: Int32, Sendable { case `default`, none, low, high, medium }
