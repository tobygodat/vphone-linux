import Foundation

public protocol AVAudioPlayerDelegate: NSObjectProtocol {
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool)
    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?)
}
extension AVAudioPlayerDelegate {
    public func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {}
    public func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?) {}
}

/// Plays in silence, and ends when the sound would. Other sounds than WAV and M4A count as one second long.
open class AVAudioPlayer: NSObject, @unchecked Sendable {
    public let url: URL?
    public let data: Data?
    open weak var delegate: (any AVAudioPlayerDelegate)?
    open var volume: Float = 1
    open var pan: Float = 0
    open var enableRate = false
    open var isMeteringEnabled = false
    open var rate: Float = 1 { didSet { if isPlaying { playhead.move(rate: speed) } } }
    open var numberOfLoops = 0 { didSet { playhead.loops = numberOfLoops } }
    private let playhead: _Playhead
    private var speed: Double { enableRate ? Double(rate) : 1 }

    public convenience init(contentsOf url: URL) throws { try self.init(contentsOf: url, fileTypeHint: nil) }
    public init(contentsOf url: URL, fileTypeHint: String?) throws {
        guard url.isFileURL, let data = try? Data(contentsOf: url) else {
            // What iOS gives for a file that is not there.
            throw NSError(domain: "NSOSStatusErrorDomain", code: 2_003_334_207)
        }
        (self.url, self.data, playhead) = (url, nil, _Playhead(duration: _Playhead.length(of: data) ?? 1))
        super.init()
        listen()
    }
    public convenience init(data: Data) throws { try self.init(data: data, fileTypeHint: nil) }
    public init(data: Data, fileTypeHint: String?) throws {
        (url, self.data, playhead) = (nil, data, _Playhead(duration: _Playhead.length(of: data) ?? 1))
        super.init()
        listen()
    }
    private func listen() {
        playhead.ended = { [weak self] in
            guard let self else { return }
            playhead.move(to: 0)
            delegate?.audioPlayerDidFinishPlaying(self, successfully: true)
        }
    }

    open var isPlaying: Bool { playhead.rate != 0 }
    open var duration: TimeInterval { playhead.duration ?? 0 }
    open var currentTime: TimeInterval { get { playhead.time } set { playhead.move(to: newValue) } }
    open var deviceCurrentTime: TimeInterval { ProcessInfo.processInfo.systemUptime }
    open var numberOfChannels: Int { 2 }

    @discardableResult open func prepareToPlay() -> Bool { true }
    @discardableResult open func play() -> Bool {
        _reached("AVAudioPlayer", "nothing is heard")
        if !isPlaying {
            playhead.loops = numberOfLoops
            playhead.move(rate: speed)
        }
        return true
    }
    @discardableResult open func play(atTime time: TimeInterval) -> Bool {
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, time - deviceCurrentTime)) { [weak self] in self?.play() }
        return true
    }
    open func pause() { playhead.move(rate: 0) }
    open func stop() { playhead.move(rate: 0) }
    open func setVolume(_ volume: Float, fadeDuration duration: TimeInterval) { self.volume = volume }
    open func updateMeters() {}
    open func averagePower(forChannel channelNumber: Int) -> Float { -160 }
    open func peakPower(forChannel channelNumber: Int) -> Float { -160 }
}
