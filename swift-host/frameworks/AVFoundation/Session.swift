@_exported import AudioToolbox
@_exported import Foundation
@_spi(Resources) import SwiftUI

func reached(_ call: String, _ note: String) {
    let record = { @MainActor @Sendable in SideEffects.reached(call, note) }
    if Thread.isMainThread { MainActor.assumeIsolated(record) } else { Task { @MainActor in record() } }
}
/// The app hears an answer on the main thread, a moment later.
func answer(_ body: @escaping () -> Void) {
    nonisolated(unsafe) let body = body
    Task { @MainActor in body() }
}

public final class AVAudioSession: NSObject, @unchecked Sendable {
    public struct Category: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let ambient = Self(rawValue: "AVAudioSessionCategoryAmbient"), soloAmbient = Self(rawValue: "AVAudioSessionCategorySoloAmbient")
        public static let playback = Self(rawValue: "AVAudioSessionCategoryPlayback"), record = Self(rawValue: "AVAudioSessionCategoryRecord")
        public static let playAndRecord = Self(rawValue: "AVAudioSessionCategoryPlayAndRecord"), multiRoute = Self(rawValue: "AVAudioSessionCategoryMultiRoute")
    }
    public struct Mode: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let `default` = Self(rawValue: "AVAudioSessionModeDefault"), voiceChat = Self(rawValue: "AVAudioSessionModeVoiceChat")
        public static let measurement = Self(rawValue: "AVAudioSessionModeMeasurement"), moviePlayback = Self(rawValue: "AVAudioSessionModeMoviePlayback")
        public static let spokenAudio = Self(rawValue: "AVAudioSessionModeSpokenAudio"), videoRecording = Self(rawValue: "AVAudioSessionModeVideoRecording")
        public static let videoChat = Self(rawValue: "AVAudioSessionModeVideoChat"), voicePrompt = Self(rawValue: "AVAudioSessionModeVoicePrompt")
    }
    public struct CategoryOptions: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let mixWithOthers = Self(rawValue: 1), duckOthers = Self(rawValue: 2), allowBluetooth = Self(rawValue: 4), allowBluetoothHFP = Self(rawValue: 4)
        public static let defaultToSpeaker = Self(rawValue: 8), interruptSpokenAudioAndMixWithOthers = Self(rawValue: 17)
        public static let allowBluetoothA2DP = Self(rawValue: 32), allowAirPlay = Self(rawValue: 64)
    }
    public struct SetActiveOptions: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let notifyOthersOnDeactivation = Self(rawValue: 1)
    }
    public enum RouteSharingPolicy: UInt, Sendable { case `default`, longFormAudio, independent, longFormVideo }
    public enum RecordPermission: UInt, Sendable { case undetermined = 1970168948, denied = 1684369017, granted = 1735552628 }
    public enum PortOverride: UInt, Sendable { case none, speaker = 1936747378 }
    public static let interruptionNotification = Notification.Name("AVAudioSessionInterruptionNotification")
    public static let routeChangeNotification = Notification.Name("AVAudioSessionRouteChangeNotification")

    private static let shared = AVAudioSession()
    public static func sharedInstance() -> AVAudioSession { shared }
    public private(set) var category = Category.soloAmbient
    public private(set) var mode = Mode.default
    public private(set) var categoryOptions: CategoryOptions = []
    public private(set) var recordPermission = RecordPermission.undetermined
    public var outputVolume: Float { 0.5 }
    public var sampleRate: Double { 48_000 }
    public var isOtherAudioPlaying: Bool { false }
    public var isInputAvailable: Bool { false }

    public func setCategory(_ category: Category) throws { self.category = category }
    public func setCategory(_ category: Category, options: CategoryOptions = []) throws { (self.category, categoryOptions) = (category, options) }
    public func setCategory(_ category: Category, mode: Mode, options: CategoryOptions = []) throws {
        (self.category, self.mode, categoryOptions) = (category, mode, options)
    }
    public func setCategory(_ category: Category, mode: Mode, policy: RouteSharingPolicy, options: CategoryOptions = []) throws {
        try setCategory(category, mode: mode, options: options)
    }
    public func setMode(_ mode: Mode) throws { self.mode = mode }
    public func setActive(_ active: Bool, options: SetActiveOptions = []) throws {}
    public func overrideOutputAudioPort(_ port: PortOverride) throws {}
    public func setPreferredSampleRate(_ rate: Double) throws {}
    public func setPreferredIOBufferDuration(_ duration: TimeInterval) throws {}
    public func requestRecordPermission(_ response: @escaping (Bool) -> Void) {
        reached("AVAudioSession.requestRecordPermission", "there is no microphone, so permission was refused")
        recordPermission = .denied
        answer { response(false) }
    }
}

public struct AVMediaType: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let audio = Self(rawValue: "soun"), video = Self(rawValue: "vide")
}
public enum AVAuthorizationStatus: Int, Sendable { case notDetermined, restricted, denied, authorized }

/// There is no camera and no microphone.
open class AVCaptureDevice: NSObject, @unchecked Sendable {
    nonisolated(unsafe) private static var status = AVAuthorizationStatus.notDetermined
    override init() {}
    open class func authorizationStatus(for mediaType: AVMediaType) -> AVAuthorizationStatus { status }
    open class func requestAccess(for mediaType: AVMediaType, completionHandler: @escaping (Bool) -> Void) {
        refuse()
        answer { completionHandler(false) }
    }
    open class func requestAccess(for mediaType: AVMediaType) async -> Bool { refuse(); return false }
    open class func `default`(for mediaType: AVMediaType) -> AVCaptureDevice? {
        reached("AVCaptureDevice.default", "there is no camera or microphone")
        return nil
    }
    private class func refuse() {
        reached("AVCaptureDevice.requestAccess", "there is no camera or microphone, so permission was refused")
        status = .denied
    }
}
