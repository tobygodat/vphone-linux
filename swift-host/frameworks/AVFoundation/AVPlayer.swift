import CoreMedia
import Foundation
@_spi(Resources) import AVFAudio

/// Its time runs without a picture or a sound. A film that the host can't read, such as one on the web, never starts.
open class AVPlayerItem: NSObject, @unchecked Sendable {
    public enum Status: Int, Sendable { case unknown, readyToPlay, failed }
    public static let didPlayToEndTimeNotification = Notification.Name("AVPlayerItemDidPlayToEndTimeNotification")
    public static let failedToPlayToEndTimeNotification = Notification.Name("AVPlayerItemFailedToPlayToEndTimeNotification")
    public static let playbackStalledNotification = Notification.Name("AVPlayerItemPlaybackStalledNotification")
    public static let timeJumpedNotification = Notification.Name("AVPlayerItemTimeJumpedNotification")

    public let asset: AVAsset
    open var preferredForwardBufferDuration: TimeInterval = 0
    let playhead: _Playhead
    var ended: (() -> Void)?

    public convenience init(url: URL) { self.init(asset: AVURLAsset(url: url)) }
    public init(asset: AVAsset) {
        (self.asset, playhead) = (asset, _Playhead(duration: asset.length))
        super.init()
        playhead.ended = { [weak self] in
            guard let self else { return }
            ended?()
            NotificationCenter.default.post(name: Self.didPlayToEndTimeNotification, object: self)
        }
    }

    open var status: Status { playhead.duration == nil ? .unknown : .readyToPlay }
    open var error: (any Error)? { nil }
    open var duration: CMTime { asset.duration }
    open var isPlaybackLikelyToKeepUp: Bool { status == .readyToPlay }
    open var isPlaybackBufferEmpty: Bool { status != .readyToPlay }
    open func currentTime() -> CMTime { CMTime(seconds: playhead.time, preferredTimescale: 1_000_000_000) }
    open func seek(to time: CMTime, completionHandler: ((Bool) -> Void)?) {
        if time.isNumeric { playhead.move(to: time.seconds) }
        guard let completionHandler else { return }
        nonisolated(unsafe) let completion = completionHandler
        DispatchQueue.main.async { completion(time.isNumeric) }
    }
}

extension Notification.Name {
    public static let AVPlayerItemDidPlayToEndTime = AVPlayerItem.didPlayToEndTimeNotification
    public static let AVPlayerItemFailedToPlayToEndTime = AVPlayerItem.failedToPlayToEndTimeNotification
    public static let AVPlayerItemPlaybackStalled = AVPlayerItem.playbackStalledNotification
    public static let AVPlayerItemTimeJumped = AVPlayerItem.timeJumpedNotification
}

@preconcurrency @MainActor open class AVPlayer: NSObject {
    public enum ActionAtItemEnd: Int, Sendable { case advance, pause, none }
    public enum TimeControlStatus: Int, Sendable { case paused, waitingToPlayAtSpecifiedRate, playing }
    public enum Status: Int, Sendable { case unknown, readyToPlay, failed }

    open private(set) var currentItem: AVPlayerItem?
    open var actionAtItemEnd = ActionAtItemEnd.pause
    open var isMuted = false
    open var volume: Float = 1
    open var defaultRate: Float = 1
    open var allowsExternalPlayback = true
    open var automaticallyWaitsToMinimizeStalling = true
    open var preventsDisplaySleepDuringVideoPlayback = true
    open var rate: Float = 0 {
        didSet {
            if rate != 0 { _reached("AVPlayer", "nothing is seen or heard; the time runs for local WAV, MP4 and M4A files") }
            currentItem?.playhead.move(rate: Double(rate))
        }
    }
    private var observers: [ObjectIdentifier: DispatchSourceTimer] = [:]

    public override init() { super.init() }
    public convenience init(url: URL) { self.init(playerItem: AVPlayerItem(url: url)) }
    public init(playerItem item: AVPlayerItem?) {
        super.init()
        replaceCurrentItem(with: item)
    }

    open var status: Status { .readyToPlay }
    open var error: (any Error)? { nil }
    open var timeControlStatus: TimeControlStatus {
        rate == 0 ? .paused : currentItem?.status == .readyToPlay ? .playing : .waitingToPlayAtSpecifiedRate
    }
    open func play() { rate = defaultRate }
    open func pause() { rate = 0 }
    open func playImmediately(atRate rate: Float) { self.rate = rate }

    open func replaceCurrentItem(with item: AVPlayerItem?) {
        currentItem?.playhead.move(rate: 0)
        currentItem?.ended = nil
        currentItem = item
        item?.playhead.move(rate: Double(rate))
        item?.ended = { [weak self] in MainActor.assumeIsolated { self?.reachedEnd() } }
    }
    func reachedEnd() { if actionAtItemEnd != .none { rate = 0 } }

    open func currentTime() -> CMTime { currentItem?.currentTime() ?? .zero }
    open func seek(to time: CMTime) { currentItem?.seek(to: time, completionHandler: nil) }
    open func seek(to time: CMTime, completionHandler: @escaping (Bool) -> Void) { currentItem?.seek(to: time, completionHandler: completionHandler) }
    open func seek(to time: CMTime, toleranceBefore: CMTime, toleranceAfter: CMTime) { seek(to: time) }
    open func seek(to time: CMTime, toleranceBefore: CMTime, toleranceAfter: CMTime, completionHandler: @escaping (Bool) -> Void) {
        seek(to: time, completionHandler: completionHandler)
    }

    /// Calls the block while the time runs.
    open func addPeriodicTimeObserver(forInterval interval: CMTime, queue: DispatchQueue?, using block: @escaping @Sendable (CMTime) -> Void) -> Any {
        let token = NSObject(), timer = DispatchSource.makeTimerSource(queue: .main), queue = queue ?? .main
        let seconds = interval.isNumeric ? max(interval.seconds, 0.01) : 1
        timer.schedule(deadline: .now() + seconds, repeating: seconds)
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.timeControlStatus == .playing else { return }
                let time = self.currentTime()
                if queue === DispatchQueue.main { block(time) } else { queue.async { block(time) } }
            }
        }
        observers[ObjectIdentifier(token)] = timer
        timer.resume()
        return token
    }
    open func removeTimeObserver(_ observer: Any) {
        observers.removeValue(forKey: ObjectIdentifier(observer as AnyObject))?.cancel()
    }
}

open class AVQueuePlayer: AVPlayer {
    private var queue: [AVPlayerItem] = []
    fileprivate var looped: AVPlayerItem?

    public override init() {
        super.init()
        actionAtItemEnd = .advance
    }
    public override convenience init(playerItem item: AVPlayerItem?) { self.init(items: item.map { [$0] } ?? []) }
    public convenience init(items: [AVPlayerItem]) {
        self.init()
        queue = items
        replaceCurrentItem(with: items.first)
    }
    open func items() -> [AVPlayerItem] { queue }
    open func canInsert(_ item: AVPlayerItem, after afterItem: AVPlayerItem?) -> Bool { !queue.contains(item) }
    open func insert(_ item: AVPlayerItem, after afterItem: AVPlayerItem?) {
        queue.insert(item, at: afterItem.flatMap { queue.firstIndex(of: $0) }.map { $0 + 1 } ?? queue.count)
        if currentItem == nil { replaceCurrentItem(with: item) }
    }
    open func remove(_ item: AVPlayerItem) {
        if item === currentItem { return advanceToNextItem() }
        queue.removeAll { $0 === item }
    }
    open func removeAllItems() {
        queue = []
        replaceCurrentItem(with: nil)
    }
    open func advanceToNextItem() {
        if !queue.isEmpty { queue.removeFirst() }
        replaceCurrentItem(with: queue.first)
    }
    override func reachedEnd() {
        if let looped {
            replaceCurrentItem(with: looped)
            looped.playhead.move(to: 0)
        } else if actionAtItemEnd == .advance {
            advanceToNextItem()
        } else {
            super.reachedEnd()
        }
    }
}

/// Starts the item again at its end, as long as the looper lives.
@preconcurrency @MainActor open class AVPlayerLooper: NSObject {
    private weak var player: AVQueuePlayer?
    public init(player: AVQueuePlayer, templateItem: AVPlayerItem) {
        self.player = player
        super.init()
        player.looped = templateItem
        if player.currentItem !== templateItem { player.replaceCurrentItem(with: templateItem) }
    }
    open func disableLooping() { player?.looped = nil }
    isolated deinit { player?.looped = nil }
}
