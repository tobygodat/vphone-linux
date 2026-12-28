import Dispatch

/// Linux tells no app that memory runs low, so its handler never runs.
public protocol DispatchSourceMemoryPressure: DispatchSourceProtocol {
    var data: DispatchSource.MemoryPressureEvent { get }
}

extension DispatchSource: DispatchSourceMemoryPressure {
    public struct MemoryPressureEvent: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let normal = Self(rawValue: 1), warning = Self(rawValue: 2), critical = Self(rawValue: 4)
        public static let all: Self = [.normal, .warning, .critical]
    }

    public var data: MemoryPressureEvent { [] }

    /// Dispatch casts every source to its own class, so this is a real source that nobody adds to.
    public class func makeMemoryPressureSource(eventMask: MemoryPressureEvent, queue: DispatchQueue? = nil) -> any DispatchSourceMemoryPressure {
        makeUserDataAddSource(queue: queue) as! DispatchSource
    }
}
