import Foundation
import FoundationNetworking
@_spi(Resources) import SwiftUI
@_spi(Resources) import UIKit

/// What the app asked for.
struct Page {
    enum Source {
        /// Nothing answers, as on a phone without a network.
        case web
        case text(String)
        case missing
    }
    let source: Source
    let request: URLRequest
    let url: URL?

    /// What is between the first `<title>` and its end.
    var title: String? {
        guard case .text(let html) = source, let start = html.range(of: "<title>", options: .caseInsensitive),
              let end = html.range(of: "</title>", options: .caseInsensitive, range: start.upperBound..<html.endIndex) else { return nil }
        return html[start.upperBound..<end.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// The host has no `SecTrust` yet, and nothing here is ever trusted.
public final class SecTrust: Sendable {}

/// Names the page and draws nothing of it. A page from the web fails as it does without a network. One from the app
/// finishes, so that an app that waits for it goes on, but its scripts never run.
open class WKWebView: _PlaceholderView {
    public let configuration: WKWebViewConfiguration
    open weak var navigationDelegate: (any WKNavigationDelegate)?
    open weak var uiDelegate: (any WKUIDelegate)?
    public let scrollView = UIScrollView()
    public let backForwardList = WKBackForwardList()

    open private(set) var url: URL?
    open private(set) var title: String?
    open private(set) var isLoading = false
    open private(set) var estimatedProgress = 0.0
    open var canGoBack: Bool { backForwardList.backItem != nil }
    open var canGoForward: Bool { backForwardList.forwardItem != nil }
    open var hasOnlySecureContent: Bool { false }
    open var serverTrust: SecTrust? { nil }

    open var customUserAgent: String?
    open var allowsBackForwardNavigationGestures = false
    open var allowsLinkPreview = true
    open var isInspectable = false
    open var pageZoom: CGFloat = 1
    open var underPageBackgroundColor: UIColor!

    private let observers = _Observers()
    private var watching: [(observer: ObjectIdentifier, key: String, observation: NSKeyValueObservation)] = []
    private var asked: Page?
    private var current: WKNavigation?

    public init(frame: CGRect, configuration: WKWebViewConfiguration) {
        self.configuration = configuration
        super.init(frame: frame)
        name = "Web page"
    }
    public override convenience init(frame: CGRect) { self.init(frame: frame, configuration: WKWebViewConfiguration()) }
    public required init?(coder: NSCoder) { nil }

    @_spi(Resources) open override var content: Group? {
        SideEffects.reached("WKWebView", "an area names the page; no page is loaded and no script runs")
        return super.content
    }

    // MARK: Loading

    @discardableResult open func load(_ request: URLRequest) -> WKNavigation? {
        guard let url = request.url else { return nil }
        return ask(url.isFileURL ? file(url) : Page(source: .web, request: request, url: url))
    }
    @discardableResult open func loadHTMLString(_ string: String, baseURL: URL?) -> WKNavigation? {
        ask(Page(source: .text(string), request: URLRequest(url: baseURL ?? Self.blank), url: baseURL))
    }
    @discardableResult open func loadFileURL(_ URL: URL, allowingReadAccessTo readAccessURL: URL) -> WKNavigation? { ask(file(URL)) }
    @discardableResult open func load(_ data: Data, mimeType: String, characterEncodingName: String, baseURL: URL) -> WKNavigation? {
        ask(Page(source: .text(mimeType.contains("html") ? String(decoding: data, as: UTF8.self) : ""), request: URLRequest(url: baseURL), url: baseURL))
    }
    @discardableResult open func reload() -> WKNavigation? { asked.flatMap { ask($0, .reload) } }
    @discardableResult open func reloadFromOrigin() -> WKNavigation? { reload() }
    open func stopLoading() {
        guard isLoading, let navigation = current else { return }
        fail(navigation, URLError.Code.cancelled.rawValue, "cancelled")
    }

    @discardableResult open func goBack() -> WKNavigation? { backForwardList.backItem.flatMap { go(to: $0) } }
    @discardableResult open func goForward() -> WKNavigation? { backForwardList.forwardItem.flatMap { go(to: $0) } }
    @discardableResult open func go(to item: WKBackForwardListItem) -> WKNavigation? {
        guard let index = backForwardList.items.firstIndex(where: { $0 === item }) else { return nil }
        return ask(item.page, .backForward, to: index)
    }

    private static let blank = URL(string: "about:blank")!

    private func file(_ url: URL) -> Page {
        let data = FileManager.default.contents(atPath: url.path), isText = ["html", "htm"].contains(url.pathExtension.lowercased())
        return Page(source: data.map { .text(isText ? String(decoding: $0, as: UTF8.self) : "") } ?? .missing, request: URLRequest(url: url), url: url)
    }

    /// The delegate hears of everything after the call has returned.
    private func ask(_ page: Page, _ type: WKNavigationType = .other, to index: Int? = nil) -> WKNavigation {
        let navigation = WKNavigation(), frame = WKFrameInfo(isMainFrame: true, request: page.request, webView: self)
        (asked, current, isLoading, estimatedProgress) = (page, navigation, true, 0.1)
        if case .web = page.source { url = page.url }
        detail = page.url?.isFileURL == true ? page.url?.lastPathComponent : page.url?.absoluteString ?? page.title
        observers.tell()
        let action = WKNavigationAction(type, page.request, in: frame)
        Later.run { [weak self] in
            guard let self, current === navigation else { return }
            guard let navigationDelegate else { return start(page, navigation, type, index) }
            navigationDelegate.webView(self, decidePolicyFor: action, preferences: configuration.defaultWebpagePreferences) { [weak self] policy, _ in
                guard let self, current === navigation else { return }
                if policy == .allow { start(page, navigation, type, index) } else { fail(navigation, 102, "Frame load interrupted", domain: "WebKitErrorDomain") }
            }
        }
        return navigation
    }

    private func start(_ page: Page, _ navigation: WKNavigation, _ type: WKNavigationType, _ index: Int?) {
        navigationDelegate?.webView(self, didStartProvisionalNavigation: navigation)
        Later.run { [weak self] in
            guard let self, current === navigation else { return }
            switch page.source {
            case .web: fail(navigation, URLError.Code.notConnectedToInternet.rawValue, "The Internet connection appears to be offline.")
            case .missing: fail(navigation, URLError.Code.fileDoesNotExist.rawValue, "The requested URL was not found on this server.")
            case .text:
                let place = page.url ?? Self.blank
                (url, title) = (place, page.title ?? "")
                if let index { backForwardList.index = index } else if type != .reload || backForwardList.currentItem == nil {
                    backForwardList.add(WKBackForwardListItem(page, at: place))
                }
                observers.tell()
                navigationDelegate?.webView(self, didCommit: navigation)
                (isLoading, estimatedProgress, current) = (false, 1, nil)
                observers.tell()
                navigationDelegate?.webView(self, didFinish: navigation)
            }
        }
    }

    private func fail(_ navigation: WKNavigation, _ code: Int, _ text: String, domain: String = NSURLErrorDomain) {
        var info: [String: Any] = [NSLocalizedDescriptionKey: text]
        if let url = asked?.url { info[NSURLErrorFailingURLErrorKey] = url }
        (isLoading, estimatedProgress, current, url) = (false, 1, nil, backForwardList.currentItem?.url)
        observers.tell()
        navigationDelegate?.webView(self, didFailProvisionalNavigation: navigation, withError: NSError(domain: domain, code: code, userInfo: info))
    }

    // MARK: Scripts

    /// Fails after the call has returned.
    open func evaluateJavaScript(_ javaScriptString: String, completionHandler: ((Any?, (any Error)?) -> Void)? = nil) {
        SideEffects.reached("WKWebView.evaluateJavaScript", "it fails, because no page is loaded")
        if let completionHandler { Later.run { completionHandler(nil, WKError(.javaScriptExceptionOccurred)) } }
    }
    @discardableResult open func evaluateJavaScript(_ javaScriptString: String) async throws -> Any? {
        SideEffects.reached("WKWebView.evaluateJavaScript", "it fails, because no page is loaded")
        throw WKError(.javaScriptExceptionOccurred)
    }

    // MARK: Observers

    public func observe<Value>(
        _ keyPath: KeyPath<WKWebView, Value>, options: NSKeyValueObservingOptions = [],
        changeHandler: @escaping (WKWebView, NSKeyValueObservedChange<Value>) -> Void
    ) -> NSKeyValueObservation {
        observers.add(to: self, keyPath, options, changeHandler)
    }

    /// For the properties that Apple says can be observed. Any other key would never change.
    open func addObserver(_ observer: UIResponder, forKeyPath keyPath: String, options: NSKeyValueObservingOptions = [], context: UnsafeMutableRawPointer?) {
        func watch<Value>(_ path: KeyPath<WKWebView, Value>) {
            let observation = observers.add(to: self, path, options) { [weak observer] view, change in
                var said: [NSKeyValueChangeKey: Any] = [.kindKey: change.kind.rawValue]
                if let value = change.newValue { said[.newKey] = value }
                if let value = change.oldValue { said[.oldKey] = value }
                if change.isPrior { said[.notificationIsPriorKey] = true }
                observer?.observeValue(forKeyPath: keyPath, of: view, change: said, context: context)
            }
            watching.append((ObjectIdentifier(observer), keyPath, observation))
        }
        switch keyPath {
        case "title": watch(\.title)
        case "URL": watch(\.url)
        case "loading", "isLoading": watch(\.isLoading)
        case "estimatedProgress": watch(\.estimatedProgress)
        case "canGoBack": watch(\.canGoBack)
        case "canGoForward": watch(\.canGoForward)
        default: SideEffects.ignore("WKWebView.addObserver(forKeyPath: \(keyPath.debugDescription))")
        }
    }
    open func removeObserver(_ observer: UIResponder, forKeyPath keyPath: String) {
        watching.removeAll { $0.observer == ObjectIdentifier(observer) && $0.key == keyPath }
    }
    open func removeObserver(_ observer: UIResponder, forKeyPath keyPath: String, context: UnsafeMutableRawPointer?) { removeObserver(observer, forKeyPath: keyPath) }
}
