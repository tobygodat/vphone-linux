import Foundation

public enum MPMusicPlaybackState: Int, Sendable { case stopped, playing, paused, interrupted, seekingForward, seekingBackward }
public enum MPMusicRepeatMode: Int, Sendable { case `default`, none, one, all }
public enum MPMusicShuffleMode: Int, Sendable { case `default`, off, songs, albums }
public enum MPMediaLibraryAuthorizationStatus: Int, Sendable { case notDetermined, denied, restricted, authorized }

/// Access is always refused.
public final class MPMediaLibrary: NSObject, @unchecked Sendable {
    public class func authorizationStatus() -> MPMediaLibraryAuthorizationStatus { .denied }
    public class func requestAuthorization(_ handler: @escaping (MPMediaLibraryAuthorizationStatus) -> Void) {
        reached("MPMediaLibrary.requestAuthorization", "access was refused")
        nonisolated(unsafe) let handler = handler
        DispatchQueue.main.async { handler(.denied) }
    }
    public class func requestAuthorization() async -> MPMediaLibraryAuthorizationStatus {
        reached("MPMediaLibrary.requestAuthorization", "access was refused")
        return .denied
    }
}

/// There is no library, so an app never gets one of these.
public final class MPMediaItem: NSObject, @unchecked Sendable {
    public let title: String? = nil, artist: String? = nil, albumTitle: String? = nil
    public let playbackDuration: TimeInterval = 0
    public let artwork: MPMediaItemArtwork? = nil
    public let playbackStoreID = ""
    private override init() {}
}

/// A player without music: it stays stopped.
public final class MPMusicPlayerController: NSObject, @unchecked Sendable {
    public static let applicationMusicPlayer = MPMusicPlayerController(), systemMusicPlayer = MPMusicPlayerController()
    public static let applicationQueuePlayer = MPMusicPlayerController()
    public let playbackState = MPMusicPlaybackState.stopped
    public let nowPlayingItem: MPMediaItem? = nil
    public let indexOfNowPlayingItem = NSNotFound
    public var currentPlaybackTime: TimeInterval = 0
    public var currentPlaybackRate: Float = 0
    public var repeatMode = MPMusicRepeatMode.default, shuffleMode = MPMusicShuffleMode.default

    private override init() {}
    public func setQueue(with storeIDs: [String]) {}
    public func prepareToPlay() {}
    public func play() { reached("MPMusicPlayerController.play", "there is no music to play") }
    public func pause() {}
    public func stop() {}
    public func skipToNextItem() {}
    public func skipToPreviousItem() {}
    public func skipToBeginning() {}
    public func beginGeneratingPlaybackNotifications() {}
    public func endGeneratingPlaybackNotifications() {}
}

extension Notification.Name {
    public static let MPMusicPlayerControllerPlaybackStateDidChange = Notification.Name("MPMusicPlayerControllerPlaybackStateDidChangeNotification")
    public static let MPMusicPlayerControllerNowPlayingItemDidChange = Notification.Name("MPMusicPlayerControllerNowPlayingItemDidChangeNotification")
}
