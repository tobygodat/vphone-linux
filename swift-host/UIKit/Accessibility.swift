import Foundation

/// The settings of a phone on which nobody changed any. No VoiceOver runs, so what an app posts is read by nobody.
@preconcurrency @MainActor public enum UIAccessibility {
    public struct Notification: RawRepresentable, Hashable, Sendable {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }
        public static let screenChanged = Self(rawValue: 1000), layoutChanged = Self(rawValue: 1001), announcement = Self(rawValue: 1008)
        public static let pageScrolled = Self(rawValue: 1009), pauseAssistiveTechnology = Self(rawValue: 1019), resumeAssistiveTechnology = Self(rawValue: 1020)
    }
    public static func post(notification: Notification, argument: Any?) {}

    public nonisolated static let isVoiceOverRunning = false, isSwitchControlRunning = false, isAssistiveTouchRunning = false
    public nonisolated static let isReduceMotionEnabled = false, prefersCrossFadeTransitions = false, isVideoAutoplayEnabled = true
    public nonisolated static let isReduceTransparencyEnabled = false, isDarkerSystemColorsEnabled = false, isInvertColorsEnabled = false
    public nonisolated static let isGrayscaleEnabled = false, isBoldTextEnabled = false, buttonShapesEnabled = false, isOnOffSwitchLabelsEnabled = false
    public nonisolated static let shouldDifferentiateWithoutColor = false, isClosedCaptioningEnabled = false, isMonoAudioEnabled = false
    public nonisolated static let isGuidedAccessEnabled = false, isShakeToUndoEnabled = true, isSpeakScreenEnabled = false, isSpeakSelectionEnabled = false

    public nonisolated static let voiceOverStatusDidChangeNotification = name("UIAccessibilityVoiceOverStatusDidChangeNotification")
    public nonisolated static let switchControlStatusDidChangeNotification = name("UIAccessibilitySwitchControlStatusDidChangeNotification")
    public nonisolated static let reduceMotionStatusDidChangeNotification = name("UIAccessibilityReduceMotionStatusDidChangeNotification")
    public nonisolated static let reduceTransparencyStatusDidChangeNotification = name("UIAccessibilityReduceTransparencyStatusDidChangeNotification")
    public nonisolated static let darkerSystemColorsStatusDidChangeNotification = name("UIAccessibilityDarkerColorsStatusDidChangeNotification")
    public nonisolated static let boldTextStatusDidChangeNotification = name("UIAccessibilityBoldTextStatusDidChangeNotification")
    public nonisolated static let announcementDidFinishNotification = name("UIAccessibilityAnnouncementDidFinishNotification")
    private nonisolated static func name(_ text: String) -> Foundation.Notification.Name { Foundation.Notification.Name(text) }
}

public struct UIAccessibilityTraits: OptionSet, Sendable {
    public let rawValue: UInt64
    public init(rawValue: UInt64) { self.rawValue = rawValue }
    public static let none = Self([]), button = Self(rawValue: 1), link = Self(rawValue: 2), image = Self(rawValue: 4), selected = Self(rawValue: 8)
    public static let playsSound = Self(rawValue: 16), keyboardKey = Self(rawValue: 32), staticText = Self(rawValue: 64), summaryElement = Self(rawValue: 128)
    public static let notEnabled = Self(rawValue: 256), updatesFrequently = Self(rawValue: 512), searchField = Self(rawValue: 1024)
    public static let startsMediaSession = Self(rawValue: 2048), adjustable = Self(rawValue: 4096), allowsDirectInteraction = Self(rawValue: 8192)
    public static let causesPageTurn = Self(rawValue: 16384), tabBar = Self(rawValue: 32768), header = Self(rawValue: 65536)
}

/// Kept for VoiceOver, which never runs here.
@preconcurrency @MainActor open class UIAccessibilityCustomAction: NSObject {
    public typealias Handler = (UIAccessibilityCustomAction) -> Bool
    open var name: String
    open var image: UIImage?
    open var actionHandler: Handler?
    open weak var target: AnyObject?
    open var selector = Selector("")

    public init(name: String, image: UIImage? = nil, actionHandler: Handler?) { (self.name, self.image, self.actionHandler) = (name, image, actionHandler) }
    public init(name: String, target: Any?, selector: Selector) { (self.name, self.target, self.selector) = (name, target as AnyObject?, selector) }
}
