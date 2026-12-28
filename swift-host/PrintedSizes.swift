import struct Foundation.CGPoint
import struct Foundation.CGRect
import struct Foundation.CGSize

// Apple prints these three as plain numbers. Foundation on Linux names every type and field. They need all of Foundation, so only
// apps that use the types link this file. See `prints_sizes` in run.
extension CGPoint: @retroactive CustomDebugStringConvertible { public var debugDescription: String { "(\(x), \(y))" } }
extension CGSize: @retroactive CustomDebugStringConvertible { public var debugDescription: String { "(\(width), \(height))" } }
extension CGRect: @retroactive CustomDebugStringConvertible {
    public var debugDescription: String { "(\(origin.x), \(origin.y), \(size.width), \(size.height))" }
}

@_cdecl("swift_host_sizes") public func printedSizes() {}
