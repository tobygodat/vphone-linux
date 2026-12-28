@_exported import Foundation

// Pixels in memory, which an app fills and reads itself. No camera or film delivers one here.

public typealias CVReturn = Int32
public typealias CVOptionFlags = UInt64
public let kCVReturnSuccess: CVReturn = 0, kCVReturnError: CVReturn = -6660, kCVReturnInvalidArgument: CVReturn = -6661
public let kCVReturnAllocationFailed: CVReturn = -6662, kCVReturnUnsupported: CVReturn = -6663
public let kCVReturnInvalidPixelFormat: CVReturn = -6680, kCVReturnInvalidSize: CVReturn = -6681
public let kCVReturnWouldExceedAllocationThreshold: CVReturn = -6689

private func code(_ text: StaticString) -> OSType {
    text.withUTF8Buffer { $0.reduce(0) { $0 << 8 | OSType($1) } }
}
public typealias OSType = UInt32
public let kCVPixelFormatType_32BGRA = code("BGRA"), kCVPixelFormatType_32RGBA = code("RGBA"), kCVPixelFormatType_32ABGR = code("ABGR")
public let kCVPixelFormatType_32ARGB: OSType = 32, kCVPixelFormatType_24RGB: OSType = 24
public let kCVPixelFormatType_OneComponent8 = code("L008")
public let kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange = code("420v"), kCVPixelFormatType_420YpCbCr8BiPlanarFullRange = code("420f")

public let kCVPixelBufferPixelFormatTypeKey = "PixelFormatType", kCVPixelBufferWidthKey = "Width", kCVPixelBufferHeightKey = "Height"
public let kCVPixelBufferBytesPerRowAlignmentKey = "BytesPerRowAlignment", kCVPixelBufferMemoryAllocatorKey = "MemoryAllocator"
public let kCVPixelBufferCGImageCompatibilityKey = "CGImageCompatibility", kCVPixelBufferCGBitmapContextCompatibilityKey = "CGBitmapContextCompatibility"
public let kCVPixelBufferIOSurfacePropertiesKey = "IOSurfaceProperties", kCVPixelBufferMetalCompatibilityKey = "MetalCompatibility"
public let kCVPixelBufferPoolMinimumBufferCountKey = "MinimumBufferCount", kCVPixelBufferPoolMaximumBufferAgeKey = "MaximumBufferAge"
public let kCVPixelBufferPoolAllocationThresholdKey = "AllocationThreshold"

public final class CVBuffer: Hashable, @unchecked Sendable {
    fileprivate struct Plane { var start: Int, width: Int, height: Int, rowBytes: Int }
    fileprivate let memory: UnsafeMutableRawPointer
    fileprivate let size: Int
    fileprivate let format: OSType
    fileprivate let planes: [Plane]
    fileprivate let isPlanar: Bool
    fileprivate let release: () -> Void

    fileprivate init(memory: UnsafeMutableRawPointer, size: Int, format: OSType, planes: [Plane], isPlanar: Bool, release: @escaping () -> Void) {
        (self.memory, self.size, self.format, self.planes, self.isPlanar, self.release) = (memory, size, format, planes, isPlanar, release)
    }
    deinit { release() }
    public static func == (a: CVBuffer, b: CVBuffer) -> Bool { a === b }
    public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}
public typealias CVImageBuffer = CVBuffer
public typealias CVPixelBuffer = CVImageBuffer

public struct CVPixelBufferLockFlags: OptionSet, Sendable {
    public let rawValue: CVOptionFlags
    public init(rawValue: CVOptionFlags) { self.rawValue = rawValue }
    public static let readOnly = Self(rawValue: 1)
}

private func bytes(_ format: OSType) -> Int? {
    switch format {
    case kCVPixelFormatType_32BGRA, kCVPixelFormatType_32RGBA, kCVPixelFormatType_32ABGR, kCVPixelFormatType_32ARGB: 4
    case kCVPixelFormatType_24RGB: 3
    case kCVPixelFormatType_OneComponent8: 1
    default: nil
    }
}

@discardableResult public func CVPixelBufferCreate(
    _ allocator: CFAllocator?, _ width: Int, _ height: Int, _ pixelFormatType: OSType, _ pixelBufferAttributes: [AnyHashable: Any]?,
    _ pixelBufferOut: UnsafeMutablePointer<CVPixelBuffer?>
) -> CVReturn {
    guard width > 0, height > 0 else { return kCVReturnInvalidSize }
    func rows(_ count: Int) -> Int { (count + 63) / 64 * 64 }
    var planes: [CVBuffer.Plane] = [], size = 0
    let isPlanar = [kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange].contains(pixelFormatType)
    if isPlanar {
        let half = ((width + 1) / 2, (height + 1) / 2)
        planes = [.init(start: 0, width: width, height: height, rowBytes: rows(width)),
                  .init(start: rows(width) * height, width: half.0, height: half.1, rowBytes: rows(half.0 * 2))]
        size = planes[1].start + planes[1].rowBytes * half.1
    } else {
        guard let each = bytes(pixelFormatType) else { return kCVReturnInvalidPixelFormat }
        planes = [.init(start: 0, width: width, height: height, rowBytes: rows(width * each))]
        size = planes[0].rowBytes * height
    }
    let memory = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 64)
    memory.initializeMemory(as: UInt8.self, repeating: 0, count: size)
    pixelBufferOut.pointee = CVBuffer(memory: memory, size: size, format: pixelFormatType, planes: planes, isPlanar: isPlanar) { memory.deallocate() }
    return kCVReturnSuccess
}

public typealias CVPixelBufferReleaseBytesCallback = @convention(c) (UnsafeMutableRawPointer?, UnsafeRawPointer?) -> Void
@discardableResult public func CVPixelBufferCreateWithBytes(
    _ allocator: CFAllocator?, _ width: Int, _ height: Int, _ pixelFormatType: OSType, _ baseAddress: UnsafeMutableRawPointer, _ bytesPerRow: Int,
    _ releaseCallback: CVPixelBufferReleaseBytesCallback?, _ releaseRefCon: UnsafeMutableRawPointer?, _ pixelBufferAttributes: [AnyHashable: Any]?,
    _ pixelBufferOut: UnsafeMutablePointer<CVPixelBuffer?>
) -> CVReturn {
    guard width > 0, height > 0 else { return kCVReturnInvalidSize }
    guard let each = bytes(pixelFormatType) else { return kCVReturnInvalidPixelFormat }
    guard bytesPerRow >= width * each else { return kCVReturnInvalidArgument }
    pixelBufferOut.pointee = CVBuffer(memory: baseAddress, size: bytesPerRow * height, format: pixelFormatType,
                                      planes: [.init(start: 0, width: width, height: height, rowBytes: bytesPerRow)], isPlanar: false) {
        releaseCallback?(releaseRefCon, baseAddress)
    }
    return kCVReturnSuccess
}

/// The memory never moves, so a lock has nothing to hold.
@discardableResult public func CVPixelBufferLockBaseAddress(_ pixelBuffer: CVPixelBuffer, _ lockFlags: CVPixelBufferLockFlags) -> CVReturn { kCVReturnSuccess }
@discardableResult public func CVPixelBufferUnlockBaseAddress(_ pixelBuffer: CVPixelBuffer, _ unlockFlags: CVPixelBufferLockFlags) -> CVReturn { kCVReturnSuccess }
public func CVPixelBufferGetBaseAddress(_ pixelBuffer: CVPixelBuffer) -> UnsafeMutableRawPointer? { pixelBuffer.memory }
public func CVPixelBufferGetWidth(_ pixelBuffer: CVPixelBuffer) -> Int { pixelBuffer.planes[0].width }
public func CVPixelBufferGetHeight(_ pixelBuffer: CVPixelBuffer) -> Int { pixelBuffer.planes[0].height }
public func CVPixelBufferGetBytesPerRow(_ pixelBuffer: CVPixelBuffer) -> Int { pixelBuffer.planes[0].rowBytes }
public func CVPixelBufferGetDataSize(_ pixelBuffer: CVPixelBuffer) -> Int { pixelBuffer.size }
public func CVPixelBufferGetPixelFormatType(_ pixelBuffer: CVPixelBuffer) -> OSType { pixelBuffer.format }
public func CVPixelBufferIsPlanar(_ pixelBuffer: CVPixelBuffer) -> Bool { pixelBuffer.isPlanar }
public func CVPixelBufferGetPlaneCount(_ pixelBuffer: CVPixelBuffer) -> Int { pixelBuffer.isPlanar ? pixelBuffer.planes.count : 0 }
private func plane(_ buffer: CVPixelBuffer, _ index: Int) -> CVBuffer.Plane? { buffer.planes.indices.contains(index) ? buffer.planes[index] : nil }
public func CVPixelBufferGetBaseAddressOfPlane(_ pixelBuffer: CVPixelBuffer, _ planeIndex: Int) -> UnsafeMutableRawPointer? {
    plane(pixelBuffer, planeIndex).map { pixelBuffer.memory + $0.start }
}
public func CVPixelBufferGetWidthOfPlane(_ pixelBuffer: CVPixelBuffer, _ planeIndex: Int) -> Int { plane(pixelBuffer, planeIndex)?.width ?? 0 }
public func CVPixelBufferGetHeightOfPlane(_ pixelBuffer: CVPixelBuffer, _ planeIndex: Int) -> Int { plane(pixelBuffer, planeIndex)?.height ?? 0 }
public func CVPixelBufferGetBytesPerRowOfPlane(_ pixelBuffer: CVPixelBuffer, _ planeIndex: Int) -> Int { plane(pixelBuffer, planeIndex)?.rowBytes ?? 0 }
public func CVImageBufferGetEncodedSize(_ imageBuffer: CVImageBuffer) -> CGSize {
    CGSize(width: CVPixelBufferGetWidth(imageBuffer), height: CVPixelBufferGetHeight(imageBuffer))
}
public func CVImageBufferGetDisplaySize(_ imageBuffer: CVImageBuffer) -> CGSize { CVImageBufferGetEncodedSize(imageBuffer) }

/// Makes a new buffer each time.
public final class CVPixelBufferPool: @unchecked Sendable {
    fileprivate let attributes: [AnyHashable: Any]
    fileprivate init(_ attributes: [AnyHashable: Any]) { self.attributes = attributes }
    fileprivate func number(_ key: String) -> Int? {
        switch attributes[key] {
        case let value as Int: value
        case let value as OSType: Int(value)
        case let value as Int32: Int(value)
        case let value as NSNumber: value.intValue
        default: nil
        }
    }
}
@discardableResult public func CVPixelBufferPoolCreate(
    _ allocator: CFAllocator?, _ poolAttributes: [AnyHashable: Any]?, _ pixelBufferAttributes: [AnyHashable: Any]?, _ poolOut: UnsafeMutablePointer<CVPixelBufferPool?>
) -> CVReturn {
    poolOut.pointee = CVPixelBufferPool(pixelBufferAttributes ?? [:])
    return kCVReturnSuccess
}
@discardableResult public func CVPixelBufferPoolCreatePixelBuffer(
    _ allocator: CFAllocator?, _ pixelBufferPool: CVPixelBufferPool, _ pixelBufferOut: UnsafeMutablePointer<CVPixelBuffer?>
) -> CVReturn {
    CVPixelBufferCreate(allocator, pixelBufferPool.number(kCVPixelBufferWidthKey) ?? 0, pixelBufferPool.number(kCVPixelBufferHeightKey) ?? 0,
                        OSType(pixelBufferPool.number(kCVPixelBufferPixelFormatTypeKey) ?? 0), nil, pixelBufferOut)
}
public struct CVPixelBufferPoolFlushFlags: OptionSet, Sendable {
    public let rawValue: CVOptionFlags
    public init(rawValue: CVOptionFlags) { self.rawValue = rawValue }
    public static let excessBuffers = Self(rawValue: 1)
}
public func CVPixelBufferPoolFlush(_ pool: CVPixelBufferPool, _ options: CVPixelBufferPoolFlushFlags) {}

/// Core Foundation's way to choose who gives the memory. There is one here.
public final class CFAllocator: @unchecked Sendable { init() {} }
public let kCFAllocatorDefault: CFAllocator! = nil
