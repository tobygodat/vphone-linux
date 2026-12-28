import UIKit

@MainActor open class WKPreferences: NSObject {
    open var minimumFontSize: CGFloat = 0
    open var javaScriptCanOpenWindowsAutomatically = false
    open var isTextInteractionEnabled = true
    open var isElementFullscreenEnabled = false
    open var isFraudulentWebsiteWarningEnabled = true
    public nonisolated override init() {}
}
@MainActor open class WKWebpagePreferences: NSObject {
    public enum ContentMode: Int, Sendable { case recommended, mobile, desktop }
    open var allowsContentJavaScript = true
    open var preferredContentMode = ContentMode.recommended
    public nonisolated override init() {}
}
public enum WKUserScriptInjectionTime: Int, Sendable { case atDocumentStart, atDocumentEnd }
@MainActor open class WKUserScript: NSObject {
    public let source: String
    public let injectionTime: WKUserScriptInjectionTime
    public let isForMainFrameOnly: Bool
    public init(source: String, injectionTime: WKUserScriptInjectionTime, forMainFrameOnly: Bool) {
        (self.source, self.injectionTime, isForMainFrameOnly) = (source, injectionTime, forMainFrameOnly)
    }
}
@MainActor open class WKScriptMessage: NSObject {
    open var body: Any { "" }
    open var name: String { "" }
    open weak var webView: WKWebView? { nil }
}
@MainActor @preconcurrency public protocol WKScriptMessageHandler: AnyObject {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage)
}
/// No page runs here, so no message ever arrives.
@MainActor open class WKUserContentController: NSObject {
    open private(set) var userScripts: [WKUserScript] = []
    public nonisolated override init() {}
    open func addUserScript(_ script: WKUserScript) { userScripts.append(script) }
    open func removeAllUserScripts() { userScripts = [] }
    open func add(_ handler: any WKScriptMessageHandler, name: String) {}
    open func removeScriptMessageHandler(forName name: String) {}
    open func removeAllScriptMessageHandlers() {}
}
@MainActor open class WKWebsiteDataStore: NSObject {
    private static let shared = WKWebsiteDataStore()
    public let isPersistent = true
    open class func `default`() -> WKWebsiteDataStore { shared }
    open class func nonPersistent() -> WKWebsiteDataStore { WKWebsiteDataStore() }
}
@MainActor open class WKProcessPool: NSObject { public nonisolated override init() {} }
public struct WKAudiovisualMediaTypes: OptionSet, Sendable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let audio = Self(rawValue: 1), video = Self(rawValue: 2), all: Self = [.audio, .video]
}
@MainActor open class WKWebViewConfiguration: NSObject {
    open var preferences = WKPreferences()
    open var defaultWebpagePreferences: WKWebpagePreferences! = WKWebpagePreferences()
    open var userContentController = WKUserContentController()
    open var websiteDataStore = WKWebsiteDataStore.default()
    open var processPool = WKProcessPool()
    open var suppressesIncrementalRendering = false
    open var allowsInlineMediaPlayback = false
    open var allowsPictureInPictureMediaPlayback = true
    open var mediaTypesRequiringUserActionForPlayback: WKAudiovisualMediaTypes = []
    open var applicationNameForUserAgent: String?
    public override init() {}
}
