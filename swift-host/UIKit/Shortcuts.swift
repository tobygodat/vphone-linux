import Foundation

/// The host has no Home Screen, so an app can set its quick actions, and no one ever picks one.
open class UIApplicationShortcutItem: NSObject, @unchecked Sendable {
    public fileprivate(set) var type: String
    public fileprivate(set) var localizedTitle: String
    public fileprivate(set) var localizedSubtitle: String?
    public fileprivate(set) var icon: UIApplicationShortcutIcon?
    public fileprivate(set) var userInfo: [String: any NSSecureCoding]?
    public fileprivate(set) var targetContentIdentifier: Any?

    public init(type: String, localizedTitle: String, localizedSubtitle: String?, icon: UIApplicationShortcutIcon?, userInfo: [String: any NSSecureCoding]? = nil) {
        (self.type, self.localizedTitle, self.localizedSubtitle, self.icon, self.userInfo) = (type, localizedTitle, localizedSubtitle, icon, userInfo)
    }
    public convenience init(type: String, localizedTitle: String) { self.init(type: type, localizedTitle: localizedTitle, localizedSubtitle: nil, icon: nil) }
}

open class UIApplicationShortcutIcon: NSObject, @unchecked Sendable {
    public enum IconType: Int, Sendable {
        case compose, play, pause, add, location, search, share, prohibit, contact, home, markLocation, favorite, love, cloud, invitation, confirmation
        case mail, message, date, time, capturePhoto, captureVideo, task, taskCompleted, alarm, bookmark, shuffle, audio, update
    }
    public init(type: IconType) {}
    public init(templateImageName: String) {}
    public init(systemImageName: String) {}
}

extension UIApplication {
    private static var shortcuts: [UIApplicationShortcutItem]?
    public var shortcutItems: [UIApplicationShortcutItem]? { get { Self.shortcuts } set { Self.shortcuts = newValue } }
}
extension UIScene.ConnectionOptions {
    /// The host never opens the app with one.
    public var shortcutItem: UIApplicationShortcutItem? { nil }
}
