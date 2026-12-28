import AVFAudio
@_spi(Resources) import UIKit

extension AVAudioSession {
    @MainActor private static let observers = _Observers()

    /// The volume never changes, so only `.initial` is ever told. Call this on the main thread.
    public func observe<Value>(
        _ path: KeyPath<AVAudioSession, Value>, options: NSKeyValueObservingOptions = [],
        changeHandler: @escaping (AVAudioSession, NSKeyValueObservedChange<Value>) -> Void
    ) -> NSKeyValueObservation {
        nonisolated(unsafe) let path = path, tell = changeHandler
        return MainActor.assumeIsolated { Self.observers.add(to: self, path, options, tell) }
    }
}
