@_exported import Foundation
@_exported import class SwiftUI.CGMutablePath
@_exported import class SwiftUI.CGPath
@_exported import enum SwiftUI.CGPathFillRule
@_exported import struct SwiftUI.CGAffineTransform
@_exported import typealias SwiftUI.CGLineCap
@_exported import typealias SwiftUI.CGLineJoin

/// A color as numbers, in sRGB or gray. Other color spaces are not available.
public final class CGColor: Hashable, @unchecked Sendable {
    private let values: [CGFloat]

    public init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) { values = [red, green, blue, alpha] }
    public init(srgbRed red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) { values = [red, green, blue, alpha] }
    public init(gray: CGFloat, alpha: CGFloat) { values = [gray, alpha] }
    private init(_ values: [CGFloat]) { self.values = values }

    public static let black = CGColor(gray: 0, alpha: 1)
    public static let white = CGColor(gray: 1, alpha: 1)
    public static let clear = CGColor(gray: 0, alpha: 0)

    /// The channels, with the opacity last.
    public var components: [CGFloat]? { values }
    public var numberOfComponents: Int { values.count }
    public var alpha: CGFloat { values[values.count - 1] }
    public func copy(alpha: CGFloat) -> CGColor? { CGColor(values.dropLast() + [alpha]) }

    public static func == (a: CGColor, b: CGColor) -> Bool { a.values == b.values }
    public func hash(into hasher: inout Hasher) { hasher.combine(values) }
}
