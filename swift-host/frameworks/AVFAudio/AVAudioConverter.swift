import Foundation

public enum AVAudioConverterInputStatus: Int, Sendable { case haveData, noDataNow, endOfStream }
public enum AVAudioConverterOutputStatus: Int, Sendable { case haveData, inputRanDry, endOfStream, error }
public typealias AVAudioConverterInputBlock = (AVAudioPacketCount, UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer?

/// Changes the rate, the channels and the kind of samples, with straight lines between samples. It can't read or write AAC or other packed sound.
open class AVAudioConverter: NSObject, @unchecked Sendable {
    public let inputFormat: AVAudioFormat
    public let outputFormat: AVAudioFormat
    open var downmix = false
    open var sampleRateConverterQuality = 0
    open var sampleRateConverterAlgorithm: String?
    open var bitRate = 0
    open var maximumOutputPacketSize: Int { Int(outputFormat.streamDescription.pointee.mBytesPerPacket) }
    private var input: AVAudioPCMBuffer?
    private var position = 0.0

    public init?(from fromFormat: AVAudioFormat, to toFormat: AVAudioFormat) {
        guard fromFormat.commonFormat != .otherFormat, toFormat.commonFormat != .otherFormat else {
            _reached("AVAudioConverter", "there is no AAC or other packed sound, so the app gets nil")
            return nil
        }
        guard fromFormat.sampleRate > 0, toFormat.sampleRate > 0 else { return nil }
        (inputFormat, outputFormat) = (fromFormat, toFormat)
        super.init()
    }

    open func reset() { (input, position) = (nil, 0) }

    open func convert(to outputBuffer: AVAudioPCMBuffer, from inputBuffer: AVAudioPCMBuffer) throws {
        guard inputFormat.sampleRate == outputFormat.sampleRate, outputBuffer.frameCapacity >= inputBuffer.frameLength else {
            throw NSError(domain: "NSOSStatusErrorDomain", code: -50)
        }
        outputBuffer.frameLength = inputBuffer.frameLength
        for frame in 0 ..< Int(inputBuffer.frameLength) { copy(inputBuffer, Double(frame), to: outputBuffer, frame) }
    }

    @discardableResult
    open func convert(to outputBuffer: AVAudioBuffer, error outError: UnsafeMutablePointer<NSError?>?,
                      withInputFrom inputBlock: @escaping AVAudioConverterInputBlock) -> AVAudioConverterOutputStatus {
        guard let output = outputBuffer as? AVAudioPCMBuffer, output.format == outputFormat else {
            outError?.pointee = NSError(domain: "NSOSStatusErrorDomain", code: -50)
            return .error
        }
        var made = 0
        output.frameLength = 0
        defer { output.frameLength = AVAudioFrameCount(made) }
        while made < Int(output.frameCapacity) {
            if let input, Int(position) < Int(input.frameLength) {
                copy(input, position, to: output, made)
                made += 1
                position += inputFormat.sampleRate / outputFormat.sampleRate
                continue
            }
            position -= Double(input?.frameLength ?? 0)
            input = nil
            var status = AVAudioConverterInputStatus.noDataNow
            let next = inputBlock(output.frameCapacity - AVAudioPacketCount(made), &status)
            if status == .endOfStream { return made > 0 ? .haveData : .endOfStream }
            guard status == .haveData, let next = next as? AVAudioPCMBuffer, next.frameLength > 0 else { return .inputRanDry }
            input = next
        }
        return .haveData
    }

    private func copy(_ input: AVAudioPCMBuffer, _ position: Double, to output: AVAudioPCMBuffer, _ frame: Int) {
        let first = Int(position), next = min(first + 1, Int(input.frameLength) - 1), part = position - Double(first)
        func sample(_ channel: Int) -> Double { input[channel, first] * (1 - part) + input[channel, next] * part }
        let channels = Int(input.format.channelCount), wanted = Int(output.format.channelCount)
        for channel in 0 ..< wanted {
            output[channel, frame] = if downmix, wanted == 1 {
                (0 ..< channels).reduce(0) { $0 + sample($1) } / Double(channels)
            } else {
                channels == 1 ? sample(0) : channel < channels ? sample(channel) : 0
            }
        }
    }
}
