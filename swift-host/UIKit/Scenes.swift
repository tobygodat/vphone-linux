@_spi(Resources) import SwiftUI

/// The app's one window on the host's one screen. Only a `UIHostingController` in it can be shown.
@preconcurrency @MainActor open class UIWindow: UIView {
    public weak var windowScene: UIWindowScene? {
        didSet {
            oldValue?.all.removeAll { $0 === self }
            windowScene?.all.append(self)
        }
    }
    public var rootViewController: UIViewController? { didSet { WindowRoot.shared.changed() } }
    public private(set) var isKeyWindow = false

    public init(windowScene: UIWindowScene) {
        super.init(frame: UIScreen.main.bounds)
        self.windowScene = windowScene
        windowScene.all.append(self)
    }
    public override init(frame: CGRect) {
        super.init(frame: frame)
        UIWindowScene.main.all.append(self)
        windowScene = nil
    }
    public convenience init() { self.init(frame: UIScreen.main.bounds) }
    public required init?(coder: NSCoder) { nil }

    open func makeKeyAndVisible() {
        makeKey()
        isHidden = false
    }
    open func makeKey() {
        for window in UIWindowScene.main.all { window.isKeyWindow = window === self }
        WindowRoot.shared.changed()
    }
}

@preconcurrency @MainActor open class UIScene: UIResponder {
    public enum ActivationState: Int, Sendable { case unattached = -1, foregroundActive, foregroundInactive, background }
    public struct ConnectionOptions {
        public let urlContexts: Set<UIOpenURLContext> = []
        public let userActivities: Set<NSUserActivity> = []
    }

    public nonisolated static let didActivateNotification = Notification.Name("UISceneDidActivateNotification")
    public nonisolated static let willDeactivateNotification = Notification.Name("UISceneWillDeactivateNotification")
    public nonisolated static let didEnterBackgroundNotification = Notification.Name("UISceneDidEnterBackgroundNotification")
    public nonisolated static let willEnterForegroundNotification = Notification.Name("UISceneWillEnterForegroundNotification")

    public let session = UISceneSession()
    public var delegate: (any UISceneDelegate)?
    public internal(set) var activationState = ActivationState.foregroundActive
    public var title: String! = ""
}

open class UIWindowScene: UIScene {
    static let main = UIWindowScene()
    /// The window that SwiftUI makes in an app that starts through it.
    static let hosted: UIWindow? = {
        guard !Startup.throughUIKit else { return nil }
        let others = main.all, window = UIWindow()
        main.all = [window] + others
        if !others.contains(where: \.isKeyWindow) { window.makeKey() }
        return window
    }()
    var all: [UIWindow] = []

    public var windows: [UIWindow] { _ = Self.hosted; return all }
    public var keyWindow: UIWindow? { windows.first { $0.isKeyWindow } }
    public let screen = UIScreen.main
    public let interfaceOrientation = UIInterfaceOrientation.portrait
    public var traitCollection: UITraitCollection { .current }
}

public enum UIInterfaceOrientation: Int, Sendable {
    case unknown, portrait, portraitUpsideDown, landscapeRight, landscapeLeft
    public var isPortrait: Bool { self == .portrait || self == .portraitUpsideDown }
    public var isLandscape: Bool { self == .landscapeLeft || self == .landscapeRight }
}

@preconcurrency @MainActor open class UISceneSession: NSObject {
    public struct Role: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let windowApplication = Role(rawValue: "UIWindowSceneSessionRoleApplication")
    }
    public let role = Role.windowApplication
    public let persistentIdentifier = "00000000-0000-4000-8000-000000000002"
    public internal(set) var configuration = UISceneConfiguration(name: nil, sessionRole: .windowApplication)
    public var userInfo: [String: Any]?
}

@preconcurrency @MainActor open class UISceneConfiguration: NSObject {
    public let name: String?
    public let role: UISceneSession.Role
    public var delegateClass: AnyClass?
    public var sceneClass: AnyClass?
    public init(name: String?, sessionRole: UISceneSession.Role) { (self.name, role) = (name, sessionRole) }
}

/// The host never opens the app with a URL or an activity, so there are none of these.
public final class UIOpenURLContext: NSObject {
    public let url: URL
    private init(_ url: URL) { self.url = url }
}

// MARK: - Delegates

@preconcurrency @MainActor public protocol UISceneDelegate: AnyObject {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions)
    func sceneDidDisconnect(_ scene: UIScene)
    func sceneDidBecomeActive(_ scene: UIScene)
    func sceneWillResignActive(_ scene: UIScene)
    func sceneWillEnterForeground(_ scene: UIScene)
    func sceneDidEnterBackground(_ scene: UIScene)
    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>)
}

extension UISceneDelegate {
    public func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {}
    public func sceneDidDisconnect(_ scene: UIScene) {}
    public func sceneDidBecomeActive(_ scene: UIScene) {}
    public func sceneWillResignActive(_ scene: UIScene) {}
    public func sceneWillEnterForeground(_ scene: UIScene) {}
    public func sceneDidEnterBackground(_ scene: UIScene) {}
    public func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {}
}

@preconcurrency @MainActor public protocol UIWindowSceneDelegate: UISceneDelegate {
    var window: UIWindow? { get set }
}
extension UIWindowSceneDelegate {
    public var window: UIWindow? { get { nil } set {} }
}

@preconcurrency @MainActor public protocol UIApplicationDelegate: AnyObject {
    var window: UIWindow? { get set }
    func application(_ application: UIApplication, willFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool
    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration
    func application(_ application: UIApplication, didDiscardSceneSessions sceneSessions: Set<UISceneSession>)
    func applicationDidBecomeActive(_ application: UIApplication)
    func applicationWillResignActive(_ application: UIApplication)
    func applicationDidEnterBackground(_ application: UIApplication)
    func applicationWillEnterForeground(_ application: UIApplication)
    func applicationWillTerminate(_ application: UIApplication)
}

extension UIApplicationDelegate {
    public var window: UIWindow? { get { nil } set {} }
    public func application(_ application: UIApplication, willFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool { true }
    public func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool { true }
    public func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                            options: UIScene.ConnectionOptions) -> UISceneConfiguration { connectingSceneSession.configuration }
    public func application(_ application: UIApplication, didDiscardSceneSessions sceneSessions: Set<UISceneSession>) {}
    public func applicationDidBecomeActive(_ application: UIApplication) {}
    public func applicationWillResignActive(_ application: UIApplication) {}
    public func applicationDidEnterBackground(_ application: UIApplication) {}
    public func applicationWillEnterForeground(_ application: UIApplication) {}
    public func applicationWillTerminate(_ application: UIApplication) {}

    /// Starts an app that has `@main` or `@UIApplicationMain` on its delegate.
    public static func main() throws {
        Startup.throughUIKit = true
        try Launch.run {
            let delegate = Startup.makeDelegate(Self.self)
            Startup.delegate = delegate
            Startup.finishLaunching(delegate)
            Startup.connect(delegate)
            return WindowView()
        }
    }
}

/// Starts an app from its `main.swift`. The delegate comes by the name of its class.
@discardableResult public func UIApplicationMain<Argument>(
    _ argc: Int32, _ argv: UnsafeMutablePointer<Argument>, _ principalClassName: String?, _ delegateClassName: String?
) -> Int32 {
    guard let name = delegateClassName, let delegate = NSClassFromString(name) as? any UIApplicationDelegate.Type else {
        fatalError("UIApplicationMain: there is no app delegate named \(delegateClassName ?? "nil").")
    }
    MainActor.assumeIsolated { try! delegate.main() }
    return 0
}

extension UIApplication {
    public struct LaunchOptionsKey: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let url = Self(rawValue: "UIApplicationLaunchOptionsURLKey")
        public static let remoteNotification = Self(rawValue: "UIApplicationLaunchOptionsRemoteNotificationKey")
        public static let shortcutItem = Self(rawValue: "UIApplicationLaunchOptionsShortcutItemKey")
    }

    /// In an app with `@UIApplicationDelegateAdaptor` this is SwiftUI's own delegate and not the app's, as on Apple.
    public var delegate: (any UIApplicationDelegate)? { Startup.delegate }
    public var connectedScenes: Set<UIScene> { [UIWindowScene.main] }
    public var openSessions: Set<UISceneSession> { [UIWindowScene.main.session] }
    public var windows: [UIWindow] { UIWindowScene.main.windows }
    public var keyWindow: UIWindow? { UIWindowScene.main.keyWindow }
}

// MARK: - Starting

@_spi(Resources) open class Maker: NSObject {
    public required override init() { super.init() }
}

@MainActor enum Startup {
    static var delegate: (any UIApplicationDelegate)?
    static var throughUIKit = false

    /// What `UIApplication.shared.delegate` is in an app that starts through SwiftUI.
    final class SwiftUIDelegate: NSObject, UIApplicationDelegate {}

    /// Calls `init()` on a class known only at run time, as the Objective-C runtime does. Every subclass of NSObject
    /// has that initializer in the same place, whether or not it is marked `required`. `Maker` must be open and the
    /// optimizer must not see this, or the initializer of `Maker` itself runs instead of the app's.
    @_optimize(none) private static func make(_ type: AnyClass) -> AnyObject? {
        guard type is NSObject.Type else { return nil }
        return unsafeBitCast(type, to: Maker.Type.self).init()
    }

    static func makeDelegate(_ type: any UIApplicationDelegate.Type) -> any UIApplicationDelegate {
        guard let made = make(type) as? any UIApplicationDelegate else {
            fatalError("The app delegate \(type) must be a subclass of UIResponder or NSObject.")
        }
        return made
    }

    static func finishLaunching(_ delegate: any UIApplicationDelegate) {
        let app = UIApplication.shared
        _ = delegate.application(app, willFinishLaunchingWithOptions: nil)
        _ = delegate.application(app, didFinishLaunchingWithOptions: nil)
        NotificationCenter.default.post(name: UIApplication.didFinishLaunchingNotification, object: app)
    }

    /// Makes the scene delegate and lets it set up its window.
    static func connect(_ delegate: any UIApplicationDelegate, inSwiftUI: Bool = false) {
        let (app, scene) = (UIApplication.shared, UIWindowScene.main)
        guard let type = sceneDelegate(delegate, inSwiftUI: inSwiftUI) else {
            Launch.shown.append {
                if !inSwiftUI { delegate.applicationDidBecomeActive(app) }
                NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: app)
            }
            return
        }
        guard let made = make(type) as? any UISceneDelegate else {
            return Launch.fail("The scene delegate \(type) must be a subclass of UIResponder or NSObject and a UISceneDelegate.")
        }
        scene.delegate = made
        made.scene(scene, willConnectTo: scene.session, options: UIScene.ConnectionOptions())
        let center = NotificationCenter.default
        made.sceneWillEnterForeground(scene)
        center.post(name: UIScene.willEnterForegroundNotification, object: scene)
        center.post(name: UIApplication.willEnterForegroundNotification, object: app)
        Launch.shown.append {
            made.sceneDidBecomeActive(scene)
            center.post(name: UIScene.didActivateNotification, object: scene)
            center.post(name: UIApplication.didBecomeActiveNotification, object: app)
        }
    }

    /// The class from the delegate's configuration, the app's Info.plist or, as in Xcode's template, the name SceneDelegate.
    private static func sceneDelegate(_ delegate: any UIApplicationDelegate, inSwiftUI: Bool) -> AnyClass? {
        let scene = UIWindowScene.main
        let configuration = delegate.application(UIApplication.shared, configurationForConnecting: scene.session, options: UIScene.ConnectionOptions())
        if let type = configuration.delegateClass { return type }
        if inSwiftUI { return nil }
        let module = String(reflecting: type(of: delegate)).prefix { $0 != "." }
        let manifest = Bundle.main.infoDictionary?["UIApplicationSceneManifest"] as? [String: Any]
        let roles = manifest?["UISceneConfigurations"] as? [String: [[String: Any]]]
        let listed = roles?[UISceneSession.Role.windowApplication.rawValue] ?? []
        let chosen = listed.first { $0["UISceneConfigurationName"] as? String == configuration.name } ?? listed.first
        let name = (chosen?["UISceneDelegateClassName"] as? String)?.split(separator: ".").last.map(String.init) ?? "SceneDelegate"
        let type: AnyClass? = NSClassFromString("\(module).\(name)")
        if type == nil, chosen != nil { Launch.fail("The app's Info.plist names the scene delegate \(name), which the app does not have.") }
        return type
    }
}

/// Shows whatever the key window has as its root.
@MainActor final class WindowRoot: ObservableObject {
    static let shared = WindowRoot()
    func changed() { objectWillChange.send() }
}

private struct WindowView: View {
    @ObservedObject private var root = WindowRoot.shared

    var body: some View {
        let window = UIWindowScene.main.keyWindow
        Group(any: content(window)).id(window?.rootViewController.map { ObjectIdentifier($0) })
    }

    private func content(_ window: UIWindow?) -> any View {
        if let host = window?.rootViewController as? any HostingController { return host.hosted }
        if let controller = window?.rootViewController {
            Launch.fail("The window shows \(type(of: controller)). The host can only show a UIHostingController.")
        } else {
            let storyboard = Bundle.main.infoDictionary?["UIMainStoryboardFile"] ?? Bundle.main.infoDictionary?["UISceneStoryboardFile"]
            Launch.fail("The app started without a visible window that has a UIHostingController."
                + (storyboard == nil ? "" : " It uses a storyboard, which the host can't load."))
        }
        return Text("")
    }
}

// MARK: - SwiftUI apps with a delegate

/// Makes the delegate when the app starts. A delegate that is an ObservableObject is also an environment object.
@preconcurrency @MainActor @propertyWrapper public struct UIApplicationDelegateAdaptor<Delegate: NSObject & UIApplicationDelegate> {
    public let wrappedValue: Delegate

    public init(_ type: Delegate.Type = Delegate.self) {
        let delegate = Startup.makeDelegate(Delegate.self) as! Delegate
        wrappedValue = delegate
        Startup.delegate = Startup.SwiftUIDelegate()
        Launch.begin = {
            Startup.finishLaunching(delegate)
            Startup.connect(delegate, inSwiftUI: true)
            return Self.surround(delegate)
        }
    }

    private static func surround(_ delegate: Delegate) -> (any View) -> any View {
        guard let object = delegate as? any ObservableObject else { return { $0 } }
        return { passing(object, to: $0) }
    }

    private static func passing(_ object: some ObservableObject, to view: any View) -> any View { Group(any: view).environmentObject(object) }
}

extension UIApplicationDelegateAdaptor where Delegate: ObservableObject {
    public var projectedValue: ObservedObject<Delegate>.Wrapper { ObservedObject(wrappedValue: wrappedValue).projectedValue }
}
