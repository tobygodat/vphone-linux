/// A piece of sound or film. Nothing makes one here, but apps name it.
public final class CMSampleBuffer: @unchecked Sendable {
    init() {}
}

/// The size and kind of a film. Nothing here has one, so its size is zero.
public final class CMFormatDescription: @unchecked Sendable {
    @_spi(Resources) public init() {}
}
public typealias CMVideoFormatDescription = CMFormatDescription
public struct CMVideoDimensions: Sendable {
    public var width: Int32
    public var height: Int32
    public init() { (width, height) = (0, 0) }
    public init(width: Int32, height: Int32) { (self.width, self.height) = (width, height) }
}
public func CMVideoFormatDescriptionGetDimensions(_ videoDesc: CMVideoFormatDescription) -> CMVideoDimensions { CMVideoDimensions() }
