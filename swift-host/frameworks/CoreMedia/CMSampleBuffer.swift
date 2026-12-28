@_exported import CoreVideo

/// A picture of a film with its time. An app may make one from its own pixels. No camera or film gives it one.
public final class CMSampleBuffer: @unchecked Sendable {
    fileprivate let image: CVImageBuffer?
    fileprivate let format: CMFormatDescription?
    fileprivate let timing: CMSampleTimingInfo
    fileprivate let attachments = [NSMutableDictionary()]
    init(image: CVImageBuffer? = nil, format: CMFormatDescription? = nil, timing: CMSampleTimingInfo = CMSampleTimingInfo()) {
        (self.image, self.format, self.timing) = (image, format, timing)
    }
    public var imageBuffer: CVImageBuffer? { image }
    public var formatDescription: CMFormatDescription? { format }
    public var presentationTimeStamp: CMTime { timing.presentationTimeStamp }
    public var duration: CMTime { timing.duration }
    public var isValid: Bool { true }
}
public typealias CMItemCount = Int
public struct CMSampleTimingInfo: Sendable {
    public var duration: CMTime, presentationTimeStamp: CMTime, decodeTimeStamp: CMTime
    public init() { self.init(duration: .invalid, presentationTimeStamp: .invalid, decodeTimeStamp: .invalid) }
    public init(duration: CMTime, presentationTimeStamp: CMTime, decodeTimeStamp: CMTime) {
        (self.duration, self.presentationTimeStamp, self.decodeTimeStamp) = (duration, presentationTimeStamp, decodeTimeStamp)
    }
}
public struct CMVideoDimensions: Hashable, Sendable {
    public var width: Int32, height: Int32
    public init() { (width, height) = (0, 0) }
    public init(width: Int32, height: Int32) { (self.width, self.height) = (width, height) }
}
public final class CMFormatDescription: @unchecked Sendable {
    public let dimensions: CMVideoDimensions
    init(_ dimensions: CMVideoDimensions) { self.dimensions = dimensions }
}
public typealias CMVideoFormatDescription = CMFormatDescription

public func CMVideoFormatDescriptionCreateForImageBuffer(
    allocator: CFAllocator?, imageBuffer: CVImageBuffer, formatDescriptionOut: UnsafeMutablePointer<CMVideoFormatDescription?>
) -> Int32 {
    formatDescriptionOut.pointee = CMFormatDescription(CMVideoDimensions(width: Int32(CVPixelBufferGetWidth(imageBuffer)), height: Int32(CVPixelBufferGetHeight(imageBuffer))))
    return 0
}
public func CMVideoFormatDescriptionGetDimensions(_ videoDesc: CMVideoFormatDescription) -> CMVideoDimensions { videoDesc.dimensions }
public func CMSampleBufferCreateReadyWithImageBuffer(
    allocator: CFAllocator?, imageBuffer: CVImageBuffer, formatDescription: CMVideoFormatDescription, sampleTiming: UnsafePointer<CMSampleTimingInfo>,
    sampleBufferOut: UnsafeMutablePointer<CMSampleBuffer?>
) -> Int32 {
    sampleBufferOut.pointee = CMSampleBuffer(image: imageBuffer, format: formatDescription, timing: sampleTiming.pointee)
    return 0
}
public func CMSampleBufferGetImageBuffer(_ sbuf: CMSampleBuffer) -> CVImageBuffer? { sbuf.image }
public func CMSampleBufferGetFormatDescription(_ sbuf: CMSampleBuffer) -> CMFormatDescription? { sbuf.format }
public func CMSampleBufferGetPresentationTimeStamp(_ sbuf: CMSampleBuffer) -> CMTime { sbuf.timing.presentationTimeStamp }
public func CMSampleBufferGetDuration(_ sbuf: CMSampleBuffer) -> CMTime { sbuf.timing.duration }
public func CMSampleBufferIsValid(_ sbuf: CMSampleBuffer) -> Bool { true }
public func CMSampleBufferDataIsReady(_ sbuf: CMSampleBuffer) -> Bool { true }
public func CMSampleBufferGetSampleAttachmentsArray(_ sbuf: CMSampleBuffer, createIfNecessary: Bool) -> [Any]? { sbuf.attachments }
public let kCMSampleAttachmentKey_DisplayImmediately = "DisplayImmediately"

/// Counts seconds since the machine started.
public final class CMClock: Sendable {
    init() {}
    public static let hostTimeClock = CMClock()
    public var time: CMTime { CMTime(seconds: ProcessInfo.processInfo.systemUptime, preferredTimescale: 1_000_000_000) }
}
public func CMClockGetHostTimeClock() -> CMClock { .hostTimeClock }
public func CMClockGetTime(_ clock: CMClock) -> CMTime { clock.time }
