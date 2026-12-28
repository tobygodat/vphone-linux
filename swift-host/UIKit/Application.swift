@_spi(Resources) import SwiftUI

@preconcurrency @MainActor open class UIResponder: NSObject {
    /// The host shows no keyboard, so an app that waits for one never hears of it. The report says so.
    private nonisolated static func keyboard(_ name: String) -> Notification.Name {
        onMain { SideEffects.ignore("Observing \(name): the host shows no keyboard and never sends it.") }
        return Notification.Name(name)
    }

    public nonisolated static var keyboardWillShowNotification: Notification.Name { keyboard("UIKeyboardWillShowNotification") }
    public nonisolated static var keyboardDidShowNotification: Notification.Name { keyboard("UIKeyboardDidShowNotification") }
    public nonisolated static var keyboardWillHideNotification: Notification.Name { keyboard("UIKeyboardWillHideNotification") }
    public nonisolated static var keyboardDidHideNotification: Notification.Name { keyboard("UIKeyboardDidHideNotification") }
    public nonisolated static var keyboardWillChangeFrameNotification: Notification.Name { keyboard("UIKeyboardWillChangeFrameNotification") }
    public nonisolated static var keyboardDidChangeFrameNotification: Notification.Name { keyboard("UIKeyboardDidChangeFrameNotification") }
    public nonisolated static let keyboardFrameBeginUserInfoKey = "UIKeyboardFrameBeginUserInfoKey"
    public nonisolated static let keyboardFrameEndUserInfoKey = "UIKeyboardFrameEndUserInfoKey"
    public nonisolated static let keyboardAnimationDurationUserInfoKey = "UIKeyboardAnimationDurationUserInfoKey"
    public nonisolated static let keyboardAnimationCurveUserInfoKey = "UIKeyboardAnimationCurveUserInfoKey"

    @preconcurrency @MainActor open var isFirstResponder: Bool { false }
    @preconcurrency @MainActor open var canBecomeFirstResponder: Bool { false }
    @discardableResult @preconcurrency @MainActor open func becomeFirstResponder() -> Bool { false }
    @discardableResult @preconcurrency @MainActor open func resignFirstResponder() -> Bool { Launch.endEditing() }

    @preconcurrency @MainActor open var keyCommands: [UIKeyCommand]? { nil }
    @preconcurrency @MainActor open func buildMenu(with builder: any UIMenuBuilder) {}

    /// The host calls none of these, because it sends no touches, keys or movements to UIKit.
    @preconcurrency @MainActor open func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {}
    @preconcurrency @MainActor open func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {}
    @preconcurrency @MainActor open func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {}
    @preconcurrency @MainActor open func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {}
    @preconcurrency @MainActor open func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {}
    @preconcurrency @MainActor open func pressesChanged(_ presses: Set<UIPress>, with event: UIPressesEvent?) {}
    @preconcurrency @MainActor open func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {}
    @preconcurrency @MainActor open func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {}
    @preconcurrency @MainActor open func motionBegan(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {}
    @preconcurrency @MainActor open func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {}
    @preconcurrency @MainActor open func motionCancelled(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {}

    /// Only for what the host lets an app observe by name, such as `WKWebView`.
    open func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {}
}

public struct UIBackgroundTaskIdentifier: RawRepresentable, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let invalid = UIBackgroundTaskIdentifier(rawValue: 0)
}

public enum UIBackgroundFetchResult: UInt, Sendable { case newData, noData, failed }

@preconcurrency @MainActor open class UIApplication: UIResponder {
    public enum State: Int, Sendable { case active, inactive, background }
    public struct OpenExternalURLOptionsKey: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let universalLinksOnly = Self(rawValue: "UIApplicationOpenURLOptionUniversalLinksOnly")
    }

    public static let shared = UIApplication()
    public nonisolated static let openSettingsURLString = "app-settings:"

    public nonisolated static let didBecomeActiveNotification = Notification.Name("UIApplicationDidBecomeActiveNotification")
    public nonisolated static let willResignActiveNotification = Notification.Name("UIApplicationWillResignActiveNotification")
    public nonisolated static let didEnterBackgroundNotification = Notification.Name("UIApplicationDidEnterBackgroundNotification")
    public nonisolated static let willEnterForegroundNotification = Notification.Name("UIApplicationWillEnterForegroundNotification")
    public nonisolated static let willTerminateNotification = Notification.Name("UIApplicationWillTerminateNotification")
    public nonisolated static let didFinishLaunchingNotification = Notification.Name("UIApplicationDidFinishLaunchingNotification")
    public nonisolated static let didReceiveMemoryWarningNotification = Notification.Name("UIApplicationDidReceiveMemoryWarningNotification")
    public nonisolated static let significantTimeChangeNotification = Notification.Name("UIApplicationSignificantTimeChangeNotification")
    public nonisolated static let userDidTakeScreenshotNotification = Notification.Name("UIApplicationUserDidTakeScreenshotNotification")

    private var lastTask = 0

    fileprivate override init() {}
    /// The app stays in front for the whole run.
    public let applicationState = State.active
    public var isIdleTimerDisabled = false
    public var applicationIconBadgeNumber = 0
    public let isRegisteredForRemoteNotifications = false
    public let supportsAlternateIcons = false
    public let alternateIconName: String? = nil
    open func setAlternateIconName(_ name: String?, completionHandler: (@MainActor @Sendable ((any Error)?) -> Void)? = nil) {
        SideEffects.reached("UIApplication.setAlternateIconName", "the app keeps its icon")
        if let completionHandler { DispatchQueue.main.async { completionHandler(name == nil ? nil : CocoaError(.featureUnsupported)) } }
    }
    open func setAlternateIconName(_ name: String?) async throws {
        SideEffects.reached("UIApplication.setAlternateIconName", "the app keeps its icon")
        if name != nil { throw CocoaError(.featureUnsupported) }
    }
    public let backgroundTimeRemaining = TimeInterval.greatestFiniteMagnitude

    /// No answer comes, as on a phone without a network.
    open func registerForRemoteNotifications() {
        SideEffects.reached("UIApplication.registerForRemoteNotifications", "there is no push service, so the app never gets a device token")
    }
    open func unregisterForRemoteNotifications() {}

    /// A phone with no other apps installed: web pages and the app's settings open, other schemes don't.
    open func canOpenURL(_ url: URL) -> Bool { ["http", "https", "app-settings"].contains(url.scheme?.lowercased()) }

    /// The app stays on screen. A check sees ["did", "open", "https://example.com"].
    open func open(_ url: URL, options: [OpenExternalURLOptionsKey: Any] = [:], completionHandler: (@MainActor @Sendable (Bool) -> Void)? = nil) {
        let opens = canOpenURL(url)
        if opens { SideEffects.record("open", url.absoluteString) }
        if let completionHandler { DispatchQueue.main.async { completionHandler(opens) } }
    }

    @discardableResult
    open func open(_ url: URL, options: [OpenExternalURLOptionsKey: Any] = [:]) async -> Bool {
        let opens = canOpenURL(url)
        if opens { SideEffects.record("open", url.absoluteString) }
        return opens
    }

    /// The app never goes to the background, so the handler never runs.
    open func beginBackgroundTask(expirationHandler: (@MainActor @Sendable () -> Void)? = nil) -> UIBackgroundTaskIdentifier {
        lastTask += 1
        return UIBackgroundTaskIdentifier(rawValue: lastTask)
    }
    open func beginBackgroundTask(withName name: String?, expirationHandler: (@MainActor @Sendable () -> Void)? = nil) -> UIBackgroundTaskIdentifier {
        beginBackgroundTask(expirationHandler: expirationHandler)
    }
    open func endBackgroundTask(_ identifier: UIBackgroundTaskIdentifier) {}
}
