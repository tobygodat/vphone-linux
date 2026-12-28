import Foundation

/// Reads and writes the samples of a WAV file. Any other sound reads as silence of its length, or of one second if the length is unknown.
open class AVAudioFile: NSObject, @unchecked Sendable {
    public let url: URL
    public let fileFormat: AVAudioFormat
    public let processingFormat: AVAudioFormat
    open private(set) var length: AVAudioFramePosition
    open var framePosition: AVAudioFramePosition = 0
    private var samples = Data()
    private var output: FileHandle?

    private static func failure(_ code: Int) -> NSError { NSError(domain: "com.apple.coreaudio.avfaudio", code: code) }

    public convenience init(forReading fileURL: URL) throws { try self.init(forReading: fileURL, commonFormat: .pcmFormatFloat32, interleaved: false) }
    public init(forReading fileURL: URL, commonFormat format: AVAudioCommonFormat, interleaved: Bool) throws {
        // What iOS gives for a file that is not there.
        guard fileURL.isFileURL, let data = try? Data(contentsOf: fileURL) else { throw Self.failure(2_003_334_207) }
        url = fileURL
        if let (found, part) = Self.wave(data) {
            (fileFormat, samples) = (found, part)
            length = AVAudioFramePosition(part.count) / AVAudioFramePosition(found.streamDescription.pointee.mBytesPerFrame)
        } else {
            _reached("AVAudioFile", "only WAV files have samples, and this one reads as silence")
            fileFormat = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
            length = AVAudioFramePosition((_Playhead.length(of: data) ?? 1) * 44_100)
        }
        guard let processing = AVAudioFormat(commonFormat: format, sampleRate: fileFormat.sampleRate, channels: fileFormat.channelCount, interleaved: interleaved) else {
            throw Self.failure(-50)
        }
        processingFormat = processing
    }

    public convenience init(forWriting fileURL: URL, settings: [String: Any]) throws {
        try self.init(forWriting: fileURL, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    }
    public init(forWriting fileURL: URL, settings: [String: Any], commonFormat format: AVAudioCommonFormat, interleaved: Bool) throws {
        guard let wanted = AVAudioFormat(settings: settings), wanted.commonFormat != .otherFormat,
              let file = AVAudioFormat(commonFormat: wanted.commonFormat, sampleRate: wanted.sampleRate, channels: wanted.channelCount, interleaved: true),
              let processing = AVAudioFormat(commonFormat: format, sampleRate: wanted.sampleRate, channels: wanted.channelCount, interleaved: interleaved) else {
            _reached("AVAudioFile", "it writes only plain samples, so the app gets an error")
            throw Self.failure(1_718_449_215)
        }
        (url, fileFormat, processingFormat, length) = (fileURL, file, processing, 0)
        try Self.header(file, bytes: 0).write(to: fileURL)
        output = try FileHandle(forWritingTo: fileURL)
    }
    deinit { try? output?.close() }
    open func close() {
        try? output?.close()
        output = nil
    }

    open func read(into buffer: AVAudioPCMBuffer) throws { try read(into: buffer, frameCount: buffer.frameCapacity) }
    open func read(into buffer: AVAudioPCMBuffer, frameCount frames: AVAudioFrameCount) throws {
        guard output == nil, buffer.format == processingFormat else { throw Self.failure(-50) }
        let count = Int(min(AVAudioFramePosition(min(frames, buffer.frameCapacity)), max(0, length - framePosition)))
        buffer.frameLength = AVAudioFrameCount(count)
        let about = fileFormat.streamDescription.pointee, frame = Int(about.mBytesPerFrame), channels = Int(about.mChannelsPerFrame)
        if !samples.isEmpty, count > 0 {
            let from = Int(framePosition) * frame, whole = AVAudioPCMBuffer(pcmFormat: fileFormat, frameCapacity: AVAudioFrameCount(count))!
            samples.copyBytes(to: whole.bytes.assumingMemoryBound(to: UInt8.self), from: from ..< from + count * frame)
            for at in 0 ..< count { for channel in 0 ..< channels { buffer[channel, at] = whole[channel, at] } }
        } else {
            for at in 0 ..< count { for channel in 0 ..< channels { buffer[channel, at] = 0 } }
        }
        framePosition += AVAudioFramePosition(count)
    }

    open func write(from buffer: AVAudioPCMBuffer) throws {
        guard let output, buffer.format == processingFormat,
              let whole = AVAudioPCMBuffer(pcmFormat: fileFormat, frameCapacity: buffer.frameLength) else { throw Self.failure(-50) }
        whole.frameLength = buffer.frameLength
        for at in 0 ..< Int(buffer.frameLength) { for channel in 0 ..< Int(fileFormat.channelCount) { whole[channel, at] = buffer[channel, at] } }
        length += AVAudioFramePosition(buffer.frameLength)
        framePosition = length
        let frame = Int(fileFormat.streamDescription.pointee.mBytesPerFrame)
        try output.seekToEnd()
        try output.write(contentsOf: Data(bytes: whole.bytes, count: Int(buffer.frameLength) * frame))
        try output.seek(toOffset: 0)
        try output.write(contentsOf: Self.header(fileFormat, bytes: Int(length) * frame))
    }

    private static func little(_ value: Int, _ count: Int) -> [UInt8] { (0 ..< count).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }

    private static func header(_ format: AVAudioFormat, bytes: Int) -> Data {
        let about = format.streamDescription.pointee, frame = Int(about.mBytesPerFrame)
        let kind = about.mFormatFlags & kAudioFormatFlagIsFloat != 0 ? 3 : 1
        return Data("RIFF".utf8 + little(36 + bytes, 4) + "WAVEfmt ".utf8 + little(16, 4) + little(kind, 2) + little(Int(about.mChannelsPerFrame), 2)
            + little(Int(about.mSampleRate), 4) + little(Int(about.mSampleRate) * frame, 4) + little(frame, 2) + little(Int(about.mBitsPerChannel), 2)
            + "data".utf8 + little(bytes, 4))
    }

    /// The format and the samples of a WAV file.
    private static func wave(_ data: Data) -> (AVAudioFormat, Data)? {
        let data = Data(data)
        func number(_ at: Int, _ count: Int) -> Int { data[at ..< at + count].reversed().reduce(0) { $0 << 8 | Int($1) } }
        func name(_ at: Int) -> String { String(decoding: data[at ..< at + 4], as: UTF8.self) }
        guard data.count > 12, name(0) == "RIFF", name(8) == "WAVE" else { return nil }
        var at = 12, format: AVAudioFormat?
        while at + 8 <= data.count {
            let size = min(number(at + 4, 4), data.count - at - 8), start = at + 8
            if name(at) == "fmt ", size >= 16 {
                // The long form of the header says what the samples are further on.
                let tag = number(start, 2) == 0xFFFE && size >= 26 ? number(start + 24, 2) : number(start, 2)
                let kind: AVAudioCommonFormat = switch (tag, number(start + 14, 2)) {
                case (1, 16): .pcmFormatInt16
                case (1, 32): .pcmFormatInt32
                case (3, 32): .pcmFormatFloat32
                case (3, 64): .pcmFormatFloat64
                default: .otherFormat
                }
                format = AVAudioFormat(commonFormat: kind, sampleRate: Double(number(start + 4, 4)), channels: UInt32(number(start + 2, 2)), interleaved: true)
            }
            if name(at) == "data" { return format.map { ($0, data.subdata(in: start ..< start + size)) } }
            at = start + size + size % 2
        }
        return nil
    }
}
