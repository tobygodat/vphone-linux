import Foundation

open class AVAudioBuffer: NSObject, @unchecked Sendable {
    public let format: AVAudioFormat
    init(format: AVAudioFormat) { self.format = format }
}

/// Holds real samples.
open class AVAudioPCMBuffer: AVAudioBuffer, @unchecked Sendable {
    public let frameCapacity: AVAudioFrameCount
    open var frameLength: AVAudioFrameCount = 0 {
        didSet { precondition(frameLength <= frameCapacity, "frameLength is more than frameCapacity") }
    }
    /// Every sample, one channel after the other unless the format is interleaved.
    let bytes: UnsafeMutableRawPointer
    private let channels: UnsafeMutablePointer<UnsafeMutableRawPointer>
    private let kind: AVAudioCommonFormat

    public init?(pcmFormat format: AVAudioFormat, frameCapacity: AVAudioFrameCount) {
        kind = format.commonFormat
        guard kind != .otherFormat else { return nil }
        self.frameCapacity = frameCapacity
        let count = Int(format.channelCount), sample = Int(format.streamDescription.pointee.mBitsPerChannel / 8)
        let size = max(1, Int(frameCapacity) * count * sample)
        bytes = .allocate(byteCount: size, alignment: 16)
        bytes.initializeMemory(as: UInt8.self, repeating: 0, count: size)
        channels = .allocate(capacity: count)
        for channel in 0 ..< count { channels[channel] = bytes + channel * sample * (format.isInterleaved ? 1 : Int(frameCapacity)) }
        super.init(format: format)
    }
    deinit {
        channels.deallocate()
        bytes.deallocate()
    }

    open var stride: Int { format.isInterleaved ? Int(format.channelCount) : 1 }
    private func data<Sample>(_ wanted: AVAudioCommonFormat, _: Sample.Type) -> UnsafePointer<UnsafeMutablePointer<Sample>>? {
        kind == wanted ? UnsafeRawPointer(channels).assumingMemoryBound(to: UnsafeMutablePointer<Sample>.self) : nil
    }
    open var floatChannelData: UnsafePointer<UnsafeMutablePointer<Float>>? { data(.pcmFormatFloat32, Float.self) }
    open var int16ChannelData: UnsafePointer<UnsafeMutablePointer<Int16>>? { data(.pcmFormatInt16, Int16.self) }
    open var int32ChannelData: UnsafePointer<UnsafeMutablePointer<Int32>>? { data(.pcmFormatInt32, Int32.self) }

    /// One sample, from -1 to 1 in every format.
    subscript(channel: Int, frame: Int) -> Double {
        get {
            let place = channels[channel], at = frame * stride
            return switch kind {
            case .pcmFormatInt16: Double(place.assumingMemoryBound(to: Int16.self)[at]) / 32_768
            case .pcmFormatInt32: Double(place.assumingMemoryBound(to: Int32.self)[at]) / 2_147_483_648
            case .pcmFormatFloat64: place.assumingMemoryBound(to: Double.self)[at]
            default: Double(place.assumingMemoryBound(to: Float.self)[at])
            }
        }
        set {
            let place = channels[channel], at = frame * stride
            switch kind {
            case .pcmFormatInt16: place.assumingMemoryBound(to: Int16.self)[at] = Int16(min(max(newValue * 32_768, -32_768), 32_767))
            case .pcmFormatInt32: place.assumingMemoryBound(to: Int32.self)[at] = Int32(min(max(newValue * 2_147_483_648, -2_147_483_648), 2_147_483_647))
            case .pcmFormatFloat64: place.assumingMemoryBound(to: Double.self)[at] = newValue
            default: place.assumingMemoryBound(to: Float.self)[at] = Float(newValue)
            }
        }
    }
}

/// Holds the packets an app puts in. Nothing here can read them.
open class AVAudioCompressedBuffer: AVAudioBuffer, @unchecked Sendable {
    public let packetCapacity: AVAudioPacketCount
    public let maximumPacketSize: Int
    public let data: UnsafeMutableRawPointer
    public let packetDescriptions: UnsafeMutablePointer<AudioStreamPacketDescription>?
    open var packetCount: AVAudioPacketCount = 0
    open var byteLength: UInt32 = 0
    open var byteCapacity: UInt32 { packetCapacity * UInt32(maximumPacketSize) }

    public init(format: AVAudioFormat, packetCapacity: AVAudioPacketCount, maximumPacketSize: Int) {
        (self.packetCapacity, self.maximumPacketSize) = (packetCapacity, maximumPacketSize)
        let size = max(1, Int(packetCapacity) * maximumPacketSize)
        data = .allocate(byteCount: size, alignment: 16)
        data.initializeMemory(as: UInt8.self, repeating: 0, count: size)
        let packets = UnsafeMutablePointer<AudioStreamPacketDescription>.allocate(capacity: max(1, Int(packetCapacity)))
        packets.initialize(repeating: AudioStreamPacketDescription(), count: max(1, Int(packetCapacity)))
        packetDescriptions = packets
        super.init(format: format)
    }
    deinit {
        data.deallocate()
        packetDescriptions?.deallocate()
    }
}
