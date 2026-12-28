@_exported import AVFAudio
@_exported import AudioToolbox
@_exported import CoreGraphics
@_exported import CoreMedia
@_exported import Foundation
@_spi(Resources) import AVFAudio

public struct AVFileType: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let mov = Self(rawValue: "com.apple.quicktime-movie"), mp4 = Self(rawValue: "public.mpeg-4"), m4v = Self(rawValue: "com.apple.m4v-video")
    public static let m4a = Self(rawValue: "com.apple.m4a-audio"), wav = Self(rawValue: "com.microsoft.waveform-audio"), mp3 = Self(rawValue: "public.mp3")
    public static let aiff = Self(rawValue: "public.aiff-audio"), caf = Self(rawValue: "com.apple.coreaudio-format")
}

/// A sound or film. The host reads the length of local WAV, MP4 and M4A files, and nothing else.
open class AVAsset: NSObject, @unchecked Sendable {
    let source: URL
    private lazy var seconds: Double? = source.isFileURL ? (try? Data(contentsOf: source, options: .alwaysMapped)).flatMap(_Playhead.length) : nil
    fileprivate init(source: URL) { self.source = source }
    /// Swift can't answer an initializer with a subclass, as `AVAsset(url:)` does on iOS.
    public convenience init(url: URL) { self.init(source: url) }

    var length: Double? { seconds }
    open var duration: CMTime { seconds.map { CMTime(seconds: $0, preferredTimescale: 600) } ?? .indefinite }
    open var isPlayable: Bool { seconds != nil }

    public struct Property<Value: Sendable>: Sendable { let read: @Sendable (AVAsset) -> Value }
    open func load<Value: Sendable>(_ property: Property<Value>) async throws -> Value {
        guard seconds != nil else { throw URLError(source.isFileURL ? .cannotDecodeContentData : .notConnectedToInternet) }
        return property.read(self)
    }
}
extension AVAsset.Property where Value == CMTime { public static var duration: Self { Self { $0.duration } } }
extension AVAsset.Property where Value == Bool { public static var isPlayable: Self { Self { $0.isPlayable } } }

open class AVURLAsset: AVAsset, @unchecked Sendable {
    public init(url: URL, options: [String: Any]? = nil) { super.init(source: url) }
    open var url: URL { source }
}
