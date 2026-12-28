import Foundation

public typealias AudioFormatID = UInt32
public typealias AudioFormatFlags = UInt32
public typealias AVAudioFrameCount = UInt32
public typealias AVAudioFramePosition = Int64
public typealias AVAudioChannelCount = UInt32
public typealias AVAudioPacketCount = UInt32
public typealias AVAudioNodeBus = Int

public let kAudioFormatLinearPCM: AudioFormatID = 0x6C70_636D
public let kAudioFormatMPEG4AAC: AudioFormatID = 0x6161_6320
public let kAudioFormatMPEG4AAC_ELD: AudioFormatID = 0x6161_6365
public let kAudioFormatMPEGLayer3: AudioFormatID = 0x2E6D_7033
public let kAudioFormatAppleLossless: AudioFormatID = 0x616C_6163
public let kAudioFormatOpus: AudioFormatID = 0x6F70_7573
public let kAudioFormatFlagIsFloat: AudioFormatFlags = 1
public let kAudioFormatFlagIsBigEndian: AudioFormatFlags = 2
public let kAudioFormatFlagIsSignedInteger: AudioFormatFlags = 4
public let kAudioFormatFlagIsPacked: AudioFormatFlags = 8
public let kAudioFormatFlagIsNonInterleaved: AudioFormatFlags = 32

public enum MPEG4ObjectID: Int, Sendable { case AAC_Main = 1, AAC_LC, AAC_SSR, AAC_LTP, AAC_SBR, aac_Scalable }

public struct AudioStreamBasicDescription: Equatable, Sendable {
    public var mSampleRate: Double = 0
    public var mFormatID: AudioFormatID = 0
    public var mFormatFlags: AudioFormatFlags = 0
    public var mBytesPerPacket: UInt32 = 0
    public var mFramesPerPacket: UInt32 = 0
    public var mBytesPerFrame: UInt32 = 0
    public var mChannelsPerFrame: UInt32 = 0
    public var mBitsPerChannel: UInt32 = 0
    public var mReserved: UInt32 = 0
    public init() {}
    public init(mSampleRate: Double, mFormatID: AudioFormatID, mFormatFlags: AudioFormatFlags, mBytesPerPacket: UInt32, mFramesPerPacket: UInt32,
                mBytesPerFrame: UInt32, mChannelsPerFrame: UInt32, mBitsPerChannel: UInt32, mReserved: UInt32) {
        (self.mSampleRate, self.mFormatID, self.mFormatFlags) = (mSampleRate, mFormatID, mFormatFlags)
        (self.mBytesPerPacket, self.mFramesPerPacket, self.mBytesPerFrame) = (mBytesPerPacket, mFramesPerPacket, mBytesPerFrame)
        (self.mChannelsPerFrame, self.mBitsPerChannel, self.mReserved) = (mChannelsPerFrame, mBitsPerChannel, mReserved)
    }
}

public struct AudioStreamPacketDescription: Sendable {
    public var mStartOffset: Int64
    public var mVariableFramesInPacket: UInt32
    public var mDataByteSize: UInt32
    public init(mStartOffset: Int64 = 0, mVariableFramesInPacket: UInt32 = 0, mDataByteSize: UInt32 = 0) {
        (self.mStartOffset, self.mVariableFramesInPacket, self.mDataByteSize) = (mStartOffset, mVariableFramesInPacket, mDataByteSize)
    }
}

public let AVFormatIDKey = "AVFormatIDKey"
public let AVSampleRateKey = "AVSampleRateKey"
public let AVNumberOfChannelsKey = "AVNumberOfChannelsKey"
public let AVLinearPCMBitDepthKey = "AVLinearPCMBitDepthKey"
public let AVLinearPCMIsBigEndianKey = "AVLinearPCMIsBigEndianKey"
public let AVLinearPCMIsFloatKey = "AVLinearPCMIsFloatKey"
public let AVLinearPCMIsNonInterleaved = "AVLinearPCMIsNonInterleaved"
public let AVEncoderAudioQualityKey = "AVEncoderAudioQualityKey"
public let AVEncoderBitRateKey = "AVEncoderBitRateKey"
public enum AVAudioQuality: Int, Sendable { case min = 0, low = 0x20, medium = 0x40, high = 0x60, max = 0x7F }

public enum AVAudioCommonFormat: UInt, Sendable { case otherFormat, pcmFormatFloat32, pcmFormatFloat64, pcmFormatInt16, pcmFormatInt32 }

open class AVAudioFormat: NSObject, @unchecked Sendable {
    public let streamDescription: UnsafePointer<AudioStreamBasicDescription>
    private var about: AudioStreamBasicDescription { streamDescription.pointee }

    private init(_ about: AudioStreamBasicDescription) {
        let place = UnsafeMutablePointer<AudioStreamBasicDescription>.allocate(capacity: 1)
        place.initialize(to: about)
        streamDescription = UnsafePointer(place)
        super.init()
    }
    deinit { streamDescription.deallocate() }

    /// Describes nothing, as Apple's does.
    public convenience override init() { self.init(AudioStreamBasicDescription()) }

    public convenience init?(streamDescription asbd: UnsafePointer<AudioStreamBasicDescription>) {
        guard asbd.pointee.mChannelsPerFrame > 0 else { return nil }
        self.init(asbd.pointee)
    }
    public convenience init?(standardFormatWithSampleRate sampleRate: Double, channels: AVAudioChannelCount) {
        self.init(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: channels, interleaved: false)
    }
    public convenience init?(commonFormat format: AVAudioCommonFormat, sampleRate: Double, channels: AVAudioChannelCount, interleaved: Bool) {
        guard format != .otherFormat, channels > 0 else { return nil }
        let bytes: UInt32 = switch format {
        case .pcmFormatInt16: 2
        case .pcmFormatFloat64: 8
        default: 4
        }
        let kind = format == .pcmFormatInt16 || format == .pcmFormatInt32 ? kAudioFormatFlagIsSignedInteger : kAudioFormatFlagIsFloat
        let frame = interleaved ? bytes * channels : bytes
        self.init(AudioStreamBasicDescription(
            mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kind | kAudioFormatFlagIsPacked | (interleaved ? 0 : kAudioFormatFlagIsNonInterleaved),
            mBytesPerPacket: frame, mFramesPerPacket: 1, mBytesPerFrame: frame, mChannelsPerFrame: channels, mBitsPerChannel: bytes * 8, mReserved: 0))
    }
    public convenience init?(settings: [String: Any]) {
        func number(_ key: String) -> Double? {
            switch settings[key] {
            case let value as any BinaryInteger: Double(value)
            case let value as any BinaryFloatingPoint: Double(value)
            case let value as Bool: value ? 1 : 0
            case let value as NSNumber: value.doubleValue
            default: nil
            }
        }
        guard let rate = number(AVSampleRateKey), let channels = number(AVNumberOfChannelsKey), channels > 0 else { return nil }
        let id = number(AVFormatIDKey).map { AudioFormatID($0) } ?? kAudioFormatLinearPCM
        guard id == kAudioFormatLinearPCM else {
            var about = AudioStreamBasicDescription()
            (about.mSampleRate, about.mFormatID, about.mFramesPerPacket, about.mChannelsPerFrame) = (rate, id, 1024, UInt32(channels))
            self.init(about)
            return
        }
        let float = number(AVLinearPCMIsFloatKey) == 1
        let format: AVAudioCommonFormat = switch (number(AVLinearPCMBitDepthKey) ?? 16, float) {
        case (64, true): .pcmFormatFloat64
        case (32, true): .pcmFormatFloat32
        case (32, false): .pcmFormatInt32
        case (16, false): .pcmFormatInt16
        default: .otherFormat
        }
        self.init(commonFormat: format, sampleRate: rate, channels: UInt32(channels), interleaved: number(AVLinearPCMIsNonInterleaved) != 1)
    }

    open var sampleRate: Double { about.mSampleRate }
    open var channelCount: AVAudioChannelCount { about.mChannelsPerFrame }
    open var isInterleaved: Bool { about.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0 }
    open var isStandard: Bool { commonFormat == .pcmFormatFloat32 && !isInterleaved }
    open var commonFormat: AVAudioCommonFormat {
        guard about.mFormatID == kAudioFormatLinearPCM, about.mFormatFlags & kAudioFormatFlagIsBigEndian == 0 else { return .otherFormat }
        let float = about.mFormatFlags & kAudioFormatFlagIsFloat != 0
        return switch (about.mBitsPerChannel, float) {
        case (32, true): .pcmFormatFloat32
        case (64, true): .pcmFormatFloat64
        case (16, false): .pcmFormatInt16
        case (32, false): .pcmFormatInt32
        default: .otherFormat
        }
    }
    open var settings: [String: Any] {
        var settings: [String: Any] = [AVFormatIDKey: about.mFormatID, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: Int(channelCount)]
        if about.mFormatID == kAudioFormatLinearPCM {
            settings[AVLinearPCMBitDepthKey] = Int(about.mBitsPerChannel)
            settings[AVLinearPCMIsFloatKey] = about.mFormatFlags & kAudioFormatFlagIsFloat != 0
            settings[AVLinearPCMIsBigEndianKey] = about.mFormatFlags & kAudioFormatFlagIsBigEndian != 0
            settings[AVLinearPCMIsNonInterleaved] = !isInterleaved
        }
        return settings
    }
    open override func isEqual(_ object: Any?) -> Bool { (object as? AVAudioFormat)?.about == about }
    open override var hash: Int { sampleRate.hashValue ^ Int(channelCount) }
    open override var description: String { "<AVAudioFormat: \(channelCount) ch, \(Int(sampleRate)) Hz, \(commonFormat)\(isInterleaved ? ", interleaved" : "")>" }
}

open class AVAudioTime: NSObject, @unchecked Sendable {
    public let hostTime: UInt64
    public let sampleTime: AVAudioFramePosition
    public let sampleRate: Double
    public let isHostTimeValid: Bool
    public let isSampleTimeValid: Bool
    public init(sampleTime: AVAudioFramePosition, atRate sampleRate: Double) {
        (hostTime, self.sampleTime, self.sampleRate, isHostTimeValid, isSampleTimeValid) = (0, sampleTime, sampleRate, false, true)
    }
    public init(hostTime: UInt64) {
        (self.hostTime, sampleTime, sampleRate, isHostTimeValid, isSampleTimeValid) = (hostTime, 0, 0, true, false)
    }
}
