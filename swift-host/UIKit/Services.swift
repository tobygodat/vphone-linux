@_spi(Resources) import SwiftUI

/// The iPhone that the host stands for.
@preconcurrency @MainActor open class UIDevice: NSObject {
    public enum BatteryState: Int, Sendable { case unknown, unplugged, charging, full }

    public static let current = UIDevice()
    public nonisolated static let orientationDidChangeNotification = Notification.Name("UIDeviceOrientationDidChangeNotification")
    public nonisolated static let batteryLevelDidChangeNotification = Notification.Name("UIDeviceBatteryLevelDidChangeNotification")
    public nonisolated static let batteryStateDidChangeNotification = Notification.Name("UIDeviceBatteryStateDidChangeNotification")

    fileprivate override init() {}
    public let name = "iPhone"
    public let model = "iPhone"
    public let localizedModel = "iPhone"
    public let systemName = "iOS"
    public let systemVersion = "27.2"
    public let userInterfaceIdiom = UIUserInterfaceIdiom.phone
    /// Apple doesn't say until the app asks for orientation notifications.
    public private(set) var orientation = UIDeviceOrientation.unknown
    /// The same in every run, so that checks repeat.
    public let identifierForVendor = UUID(uuidString: "00000000-0000-4000-8000-000000000001")
    public var isBatteryMonitoringEnabled = false
    public let batteryLevel: Float = -1
    public let batteryState = BatteryState.unknown
    public let isMultitaskingSupported = true
    public func beginGeneratingDeviceOrientationNotifications() { orientation = .portrait }
    public func endGeneratingDeviceOrientationNotifications() { orientation = .unknown }
}

public enum UIDeviceOrientation: Int, Sendable {
    case unknown, portrait, portraitUpsideDown, landscapeLeft, landscapeRight, faceUp, faceDown
    public var isPortrait: Bool { self == .portrait || self == .portraitUpsideDown }
    public var isLandscape: Bool { self == .landscapeLeft || self == .landscapeRight }
    public var isFlat: Bool { self == .faceUp || self == .faceDown }
    public var isValidInterfaceOrientation: Bool { isPortrait || isLandscape }
}

/// The size of the host's Phone layout.
@preconcurrency @MainActor open class UIScreen: NSObject {
    public static let main = UIScreen()

    fileprivate override init() {}
    public let bounds = CGRect(x: 0, y: 0, width: 402, height: 874)
    public let nativeBounds = CGRect(x: 0, y: 0, width: 1206, height: 2622)
    public let scale: CGFloat = 3
    public let nativeScale: CGFloat = 3
    public let maximumFramesPerSecond = 120
    public let isCaptured = false
    public var traitCollection: UITraitCollection { .current }
    public var brightness: CGFloat = 0.5 { didSet { brightness = min(max(brightness, 0), 1) } }
}

// MARK: - Pasteboard

/// The pasteboard starts empty in every run. A check sees what was copied: ["did", "copy", "the text"].
open class UIPasteboard: NSObject, @unchecked Sendable {
    private enum Item {
        case string(String), url(URL), image(UIImage)
    }

    public static let general = UIPasteboard()
    public static let changedNotification = Notification.Name("UIPasteboardChangedNotification")

    private let lock = NSLock()
    private var items: [Item] = []
    private var changes = 0

    private override init() {}

    private func read<Value>(_ pick: (Item) -> Value?) -> [Value] { lock.withLock { items.compactMap(pick) } }

    private func write(_ new: [Item], _ described: [String]) {
        lock.withLock { (items, changes) = (new, changes + 1) }
        onMain {
            for text in described { SideEffects.record("copy", text) }
            NotificationCenter.default.post(name: Self.changedNotification, object: self)
        }
    }

    public var changeCount: Int { lock.withLock { changes } }
    public var numberOfItems: Int { lock.withLock { items.count } }

    public var strings: [String]? {
        get {
            read {
                switch $0 {
                case .string(let text): text
                case .url(let url): url.absoluteString
                case .image: nil
                }
            }
        }
        set { write((newValue ?? []).map(Item.string), newValue ?? []) }
    }
    public var urls: [URL]? {
        get { read { if case .url(let url) = $0 { url } else { nil } } }
        set { write((newValue ?? []).map(Item.url), (newValue ?? []).map(\.absoluteString)) }
    }
    public var images: [UIImage]? {
        get { read { if case .image(let image) = $0 { image } else { nil } } }
        set { write((newValue ?? []).map(Item.image), (newValue ?? []).map { _ in "image" }) }
    }

    public var string: String? { get { strings?.first } set { strings = newValue.map { [$0] } } }
    public var url: URL? { get { urls?.first } set { urls = newValue.map { [$0] } } }
    public var image: UIImage? { get { images?.first } set { images = newValue.map { [$0] } } }
    public var hasStrings: Bool { !(strings ?? []).isEmpty }
    public var hasURLs: Bool { !(urls ?? []).isEmpty }
    public var hasImages: Bool { !(images ?? []).isEmpty }
}

func onMain(_ body: @escaping @MainActor @Sendable () -> Void) {
    if Thread.isMainThread { MainActor.assumeIsolated(body) } else { Task { @MainActor in body() } }
}

// MARK: - Haptics

/// A check sees haptics as ["did", "haptic", "impact medium"].
@preconcurrency @MainActor open class UIFeedbackGenerator: NSObject {
    public nonisolated override init() {}
    open func prepare() {}
}

@preconcurrency @MainActor open class UIImpactFeedbackGenerator: UIFeedbackGenerator {
    public enum FeedbackStyle: Int, Sendable { case light, medium, heavy, soft, rigid }
    private let style: FeedbackStyle
    public nonisolated init(style: FeedbackStyle) { self.style = style }
    public nonisolated override convenience init() { self.init(style: .medium) }
    open func impactOccurred() { SideEffects.record("haptic", "impact \(style)") }
    open func impactOccurred(intensity: CGFloat) { impactOccurred() }
}

@preconcurrency @MainActor open class UINotificationFeedbackGenerator: UIFeedbackGenerator {
    public enum FeedbackType: Int, Sendable { case success, warning, error }
    open func notificationOccurred(_ type: FeedbackType) { SideEffects.record("haptic", "notification \(type)") }
}

@preconcurrency @MainActor open class UISelectionFeedbackGenerator: UIFeedbackGenerator {
    open func selectionChanged() { SideEffects.record("haptic", "selection") }
}
