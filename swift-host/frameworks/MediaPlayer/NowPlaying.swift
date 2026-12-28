@_exported import AVFoundation
@_spi(Resources) import SwiftUI
import UIKit

public let MPMediaItemPropertyTitle = "title", MPMediaItemPropertyAlbumTitle = "albumTitle", MPMediaItemPropertyArtist = "artist"
public let MPMediaItemPropertyAlbumArtist = "albumArtist", MPMediaItemPropertyGenre = "genre", MPMediaItemPropertyComposer = "composer"
public let MPMediaItemPropertyPlaybackDuration = "playbackDuration", MPMediaItemPropertyArtwork = "artwork"
public let MPMediaItemPropertyAlbumTrackNumber = "albumTrackNumber", MPMediaItemPropertyAlbumTrackCount = "albumTrackCount"
public let MPNowPlayingInfoPropertyElapsedPlaybackTime = "MPNowPlayingInfoPropertyElapsedPlaybackTime"
public let MPNowPlayingInfoPropertyPlaybackRate = "MPNowPlayingInfoPropertyPlaybackRate"
public let MPNowPlayingInfoPropertyDefaultPlaybackRate = "MPNowPlayingInfoPropertyDefaultPlaybackRate"
public let MPNowPlayingInfoPropertyIsLiveStream = "MPNowPlayingInfoPropertyIsLiveStream"
public let MPNowPlayingInfoPropertyMediaType = "MPNowPlayingInfoPropertyMediaType"
public let MPNowPlayingInfoPropertyPlaybackQueueIndex = "MPNowPlayingInfoPropertyPlaybackQueueIndex"
public let MPNowPlayingInfoPropertyPlaybackQueueCount = "MPNowPlayingInfoPropertyPlaybackQueueCount"

public enum MPNowPlayingInfoMediaType: UInt, Sendable { case none, audio, video }
public enum MPNowPlayingPlaybackState: UInt, Sendable { case unknown, playing, paused, stopped, interrupted }

public final class MPMediaItemArtwork: NSObject, @unchecked Sendable {
    public let bounds: CGRect
    private let draw: (CGSize) -> UIImage
    public init(boundsSize: CGSize, requestHandler: @escaping (CGSize) -> UIImage) { (bounds, draw) = (CGRect(origin: .zero, size: boundsSize), requestHandler) }
    public func image(at size: CGSize) -> UIImage? { draw(size) }
}

func reached(_ call: String, _ note: String) {
    if Thread.isMainThread { MainActor.assumeIsolated { SideEffects.reached(call, note) } } else { Task { @MainActor in SideEffects.reached(call, note) } }
}

/// Keeps what the app says is playing. The host has no lock screen to show it.
public final class MPNowPlayingInfoCenter: NSObject, @unchecked Sendable {
    private static let shared = MPNowPlayingInfoCenter()
    public class func `default`() -> MPNowPlayingInfoCenter { shared }
    public var nowPlayingInfo: [String: Any]? { didSet { if nowPlayingInfo != nil { reached("MPNowPlayingInfoCenter", "there is no lock screen to show it") } } }
    public var playbackState = MPNowPlayingPlaybackState.unknown
}

public enum MPRemoteCommandHandlerStatus: Int, Sendable { case success = 0, noSuchContent = 100, noActionableNowPlayingItem = 110, deviceNotFound = 120, commandFailed = 200 }
open class MPRemoteCommandEvent: NSObject, @unchecked Sendable {
    public let command: MPRemoteCommand
    public let timestamp: TimeInterval = 0
    init(_ command: MPRemoteCommand) { self.command = command }
}
public final class MPSkipIntervalCommandEvent: MPRemoteCommandEvent, @unchecked Sendable { public let interval: TimeInterval = 0 }
public final class MPChangePlaybackPositionCommandEvent: MPRemoteCommandEvent, @unchecked Sendable { public let positionTime: TimeInterval = 0 }
public final class MPChangePlaybackRateCommandEvent: MPRemoteCommandEvent, @unchecked Sendable { public let playbackRate: Float = 1 }

/// Nobody presses these buttons here, so a handler is never called.
open class MPRemoteCommand: NSObject, @unchecked Sendable {
    open var isEnabled = true
    @discardableResult open func addTarget(handler: @escaping (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus) -> Any { NSObject() }
    open func removeTarget(_ target: Any?) {}
}
public final class MPSkipIntervalCommand: MPRemoteCommand, @unchecked Sendable { public var preferredIntervals: [NSNumber] = [] }
public final class MPChangePlaybackPositionCommand: MPRemoteCommand, @unchecked Sendable {}
public final class MPChangePlaybackRateCommand: MPRemoteCommand, @unchecked Sendable { public var supportedPlaybackRates: [NSNumber] = [] }

public final class MPRemoteCommandCenter: NSObject, @unchecked Sendable {
    private static let one = MPRemoteCommandCenter()
    public class func shared() -> MPRemoteCommandCenter {
        reached("MPRemoteCommandCenter", "nobody presses its buttons")
        return one
    }
    public let playCommand = MPRemoteCommand(), pauseCommand = MPRemoteCommand(), stopCommand = MPRemoteCommand(), togglePlayPauseCommand = MPRemoteCommand()
    public let nextTrackCommand = MPRemoteCommand(), previousTrackCommand = MPRemoteCommand()
    public let skipForwardCommand = MPSkipIntervalCommand(), skipBackwardCommand = MPSkipIntervalCommand()
    public let changePlaybackPositionCommand = MPChangePlaybackPositionCommand(), changePlaybackRateCommand = MPChangePlaybackRateCommand()
}

/// A slider that doesn't change the volume.
open class MPVolumeView: UIView {
    private let slider = UISlider()
    open var showsVolumeSlider = true { didSet { slider.isHidden = !showsVolumeSlider } }
    open var showsRouteButton = true

    public override init(frame: CGRect) {
        super.init(frame: frame)
        slider.value = AVAudioSession.sharedInstance().outputVolume
        slider.frame = bounds
        slider.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(slider)
        reached("MPVolumeView", "its slider doesn't change the volume")
    }
    public required init?(coder: NSCoder) { nil }
}
