/// A PNG or JPEG picture and the size to treat it as. The host never reads or changes its pixels.
public final class CGImage: @unchecked Sendable {
    @_spi(Resources) public let data: Data
    public let width: Int
    public let height: Int

    @_spi(Resources) public init(data: Data, width: Int, height: Int) { (self.data, self.width, self.height) = (data, width, height) }

    public var bitsPerComponent: Int { 8 }
    /// A JPEG picture has no transparent parts. Any other may have some.
    public var alphaInfo: CGImageAlphaInfo { data.first == 0xff ? .noneSkipLast : .premultipliedLast }
    public var bitsPerPixel: Int { 32 }
    public var bytesPerRow: Int { width * 4 }
    public var colorSpace: CGColorSpace? { CGColorSpaceCreateDeviceRGB() }
}

public enum CGBlendMode: Int32, Sendable {
    case normal, multiply, screen, overlay, darken, lighten, colorDodge, colorBurn, softLight, hardLight, difference, exclusion
    case hue, saturation, color, luminosity, clear, copy, sourceIn, sourceOut, sourceAtop, destinationOver, destinationIn
    case destinationOut, destinationAtop, xor, plusDarker, plusLighter
}
