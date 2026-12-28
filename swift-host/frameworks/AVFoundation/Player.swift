import Foundation

public protocol AVAudioPlayerDelegate: AnyObject {
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool)
    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?)
}
extension AVAudioPlayerDelegate {
    public func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {}
    public func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?) {}
}

/// Silent. A sound that doesn't repeat for ever ends a moment after it starts.
open class AVAudioPlayer: NSObject, @unchecked Sendable {
    open weak var delegate: (any AVAudioPlayerDelegate)?
    public let url: URL?
    public let data: Data?
    open var volume: Float = 1
    open var pan: Float = 0
    open var rate: Float = 1
    open var enableRate = false
    open var isMeteringEnabled = false
    open var numberOfLoops = 0
    open var currentTime: TimeInterval = 0
    open var duration: TimeInterval { 0 }
    open var numberOfChannels: Int { 2 }
    open private(set) var isPlaying = false
    private var turn = 0

    public init(contentsOf url: URL) throws {
        (self.url, data) = (url, nil)
        _ = try Data(contentsOf: url, options: .alwaysMapped)
    }
    public init(contentsOf url: URL, fileTypeHint: String?) throws {
        (self.url, data) = (url, nil)
        _ = try Data(contentsOf: url, options: .alwaysMapped)
    }
    public init(data: Data) throws { (url, self.data) = (nil, data) }

    @discardableResult open func prepareToPlay() -> Bool { true }
    @discardableResult open func play() -> Bool {
        reached("AVAudioPlayer.play", "there is no sound, and it ended at once")
        isPlaying = true
        turn += 1
        guard numberOfLoops >= 0 else { return true }
        let turn = turn
        answer { [weak self] in
            guard let self, self.turn == turn, isPlaying else { return }
            isPlaying = false
            delegate?.audioPlayerDidFinishPlaying(self, successfully: true)
        }
        return true
    }
    @discardableResult open func play(atTime time: TimeInterval) -> Bool { play() }
    open func pause() { isPlaying = false }
    open func stop() { isPlaying = false }
    open func setVolume(_ volume: Float, fadeDuration duration: TimeInterval) { self.volume = volume }
    open func updateMeters() {}
    open func averagePower(forChannel channel: Int) -> Float { -160 }
    open func peakPower(forChannel channel: Int) -> Float { -160 }
}

public struct CMTime: Comparable, Hashable, Sendable {
    public var value: Int64
    public var timescale: Int32
    private var isValidTime = true
    public init(value: Int64, timescale: Int32) { (self.value, self.timescale) = (value, timescale) }
    public init(seconds: Double, preferredTimescale: Int32) { self.init(value: Int64((seconds * Double(preferredTimescale)).rounded()), timescale: preferredTimescale) }
    private init(invalid: Void) { (value, timescale, isValidTime) = (0, 0, false) }
    public static let zero = CMTime(value: 0, timescale: 1), invalid = CMTime(invalid: ()), indefinite = CMTime(invalid: ())
    public var seconds: Double { isValidTime ? Double(value) / Double(timescale) : .nan }
    public var isValid: Bool { isValidTime }
    public var isNumeric: Bool { isValidTime }
    public var isIndefinite: Bool { !isValidTime }
    public static func < (a: Self, b: Self) -> Bool { a.seconds < b.seconds }
}
public typealias CMTimeScale = Int32
public typealias CMTimeValue = Int64
public func CMTimeMake(value: Int64, timescale: Int32) -> CMTime { CMTime(value: value, timescale: timescale) }
public func CMTimeMakeWithSeconds(_ seconds: Double, preferredTimescale: Int32) -> CMTime { CMTime(seconds: seconds, preferredTimescale: preferredTimescale) }
public func CMTimeGetSeconds(_ time: CMTime) -> Double { time.seconds }

open class AVPlayerItem: NSObject, @unchecked Sendable {
    public enum Status: Int, Sendable { case unknown, readyToPlay, failed }
    public static let didPlayToEndTimeNotification = Notification.Name("AVPlayerItemDidPlayToEndTimeNotification")
    let url: URL?
    fileprivate var time = CMTime.zero
    public init(url: URL) { self.url = url }
    open var status: Status { .unknown }
    open var error: (any Error)? { nil }
    open var duration: CMTime { .indefinite }
    open func currentTime() -> CMTime { time }
}
extension NSNotification.Name { public static let AVPlayerItemDidPlayToEndTime = AVPlayerItem.didPlayToEndTimeNotification }

/// Never has a frame or a sound to play, as with a file that is still loading.
open class AVPlayer: NSObject, @unchecked Sendable {
    public enum Status: Int, Sendable { case unknown, readyToPlay, failed }
    public enum TimeControlStatus: Int, Sendable { case paused, waitingToPlayAtSpecifiedRate, playing }
    open private(set) var currentItem: AVPlayerItem?
    open var rate: Float = 0
    open var volume: Float = 1
    open var isMuted = false
    open var automaticallyWaitsToMinimizeStalling = true
    open var allowsExternalPlayback = true
    open var status: Status { .unknown }
    open var error: (any Error)? { nil }
    open var timeControlStatus: TimeControlStatus { rate == 0 ? .paused : .waitingToPlayAtSpecifiedRate }

    public override init() {}
    public init(url: URL) { currentItem = AVPlayerItem(url: url) }
    public init(playerItem item: AVPlayerItem?) { currentItem = item }
    open func play() {
        reached("AVPlayer.play", "nothing plays and the time stands still")
        rate = 1
    }
    open func pause() { rate = 0 }
    open func replaceCurrentItem(with item: AVPlayerItem?) { currentItem = item }
    open func currentTime() -> CMTime { currentItem?.time ?? .zero }
    open func seek(to time: CMTime) { currentItem?.time = time }
    open func seek(to time: CMTime, completionHandler: @escaping (Bool) -> Void) {
        seek(to: time)
        answer { completionHandler(true) }
    }
    open func seek(to time: CMTime, toleranceBefore: CMTime, toleranceAfter: CMTime) { seek(to: time) }
    open func addPeriodicTimeObserver(forInterval interval: CMTime, queue: DispatchQueue?, using block: @escaping (CMTime) -> Void) -> Any { NSObject() }
    open func removeTimeObserver(_ observer: Any) {}
}
