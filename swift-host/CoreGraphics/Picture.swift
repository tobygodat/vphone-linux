/// A PNG or JPEG picture and the size to treat it as. The host never reads or changes its pixels.
public final class CGImage: @unchecked Sendable {
    @_spi(Resources) public let data: Data
    public let width: Int
    public let height: Int

    @_spi(Resources) public init(data: Data, width: Int, height: Int) { (self.data, self.width, self.height) = (data, width, height) }

    public var bitsPerComponent: Int { 8 }
    public var bitsPerPixel: Int { 32 }
    public var bytesPerRow: Int { width * 4 }
}

public enum CGBlendMode: Int32, Sendable {
    case normal, multiply, screen, overlay, darken, lighten, colorDodge, colorBurn, softLight, hardLight, difference, exclusion
    case hue, saturation, color, luminosity, clear, copy, sourceIn, sourceOut, sourceAtop, destinationOver, destinationIn
    case destinationOut, destinationAtop, xor, plusDarker, plusLighter
}
