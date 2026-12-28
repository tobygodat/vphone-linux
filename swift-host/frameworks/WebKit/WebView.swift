@_exported import FoundationNetworking
@_exported import UIKit
@_spi(Resources) import SwiftUI

open class WKNavigation: NSObject {}
public enum WKNavigationActionPolicy: Int, Sendable { case cancel, allow, download }
public enum WKNavigationResponsePolicy: Int, Sendable { case cancel, allow, download }
public enum WKNavigationType: Int, Sendable { case linkActivated, formSubmitted, backForward, reload, formResubmitted, other = -1 }

@MainActor open class WKFrameInfo: NSObject {
    public let isMainFrame = true
    public let request: URLRequest
    init(_ request: URLRequest) { self.request = request }
}
@MainActor open class WKNavigationAction: NSObject {
    public let request: URLRequest
    public let navigationType = WKNavigationType.other
    public let sourceFrame: WKFrameInfo
    public var targetFrame: WKFrameInfo? { sourceFrame }
    init(_ request: URLRequest) { (self.request, sourceFrame) = (request, WKFrameInfo(request)) }
}
@MainActor open class WKNavigationResponse: NSObject {
    public let response: URLResponse
    public let isForMainFrame = true
    public let canShowMIMEType = true
    init(_ response: URLResponse) { self.response = response }
}

@MainActor @preconcurrency public protocol WKNavigationDelegate: AnyObject {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void)
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!)
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error)
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!)
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!)
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error)
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView)
}
extension WKNavigationDelegate {
    public func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        Task { decisionHandler(await self.webView(webView, decidePolicyFor: navigationAction)) }
    }
    public func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy { .allow }
    public func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {}
    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {}
    public func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {}
    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {}
    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {}
    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {}
}
@MainActor @preconcurrency public protocol WKUIDelegate: AnyObject {}

/// Names the page. A page on the network fails to load as it does offline. HTML that the app gives it finishes, undrawn.
open class WKWebView: _PlaceholderView {
    public let configuration: WKWebViewConfiguration
    open weak var navigationDelegate: (any WKNavigationDelegate)?
    open weak var uiDelegate: (any WKUIDelegate)?
    open private(set) var url: URL? { didSet { if let url { detail = url.absoluteString } } }
    open private(set) var title: String?
    open private(set) var isLoading = false
    open private(set) var estimatedProgress = 0.0
    open private(set) var canGoBack = false
    open private(set) var canGoForward = false
    open var hasOnlySecureContent: Bool { url?.scheme == "https" }
    open var allowsBackForwardNavigationGestures = false
    open var allowsLinkPreview = true
    open var customUserAgent: String?
    open var isInspectable = false
    open var pageZoom: CGFloat = 1
    private var current: WKNavigation?
    private var reloads: (() -> Void)?

    public init(frame: CGRect, configuration: WKWebViewConfiguration) {
        self.configuration = configuration
        super.init(frame: frame)
        name = "Web page"
    }
    public override convenience init(frame: CGRect) { self.init(frame: frame, configuration: WKWebViewConfiguration()) }
    public required init?(coder: NSCoder) { nil }

    @discardableResult open func load(_ request: URLRequest) -> WKNavigation? {
        SideEffects.reached("WKWebView.load", "the page was not loaded, as if offline")
        reloads = { [weak self] in _ = self?.load(request) }
        return start(request) { view, navigation in
            view.navigationDelegate?.webView(view, didFailProvisionalNavigation: navigation, withError: URLError(.notConnectedToInternet))
        }
    }
    @discardableResult open func loadHTMLString(_ html: String, baseURL: URL?) -> WKNavigation? {
        SideEffects.reached("WKWebView.loadHTMLString", "the HTML was not drawn")
        reloads = { [weak self] in _ = self?.loadHTMLString(html, baseURL: baseURL) }
        return start(URLRequest(url: baseURL ?? URL(string: "about:blank")!)) { view, navigation in
            if let range = html.range(of: "(?<=<title>).*?(?=</title>)", options: [.regularExpression, .caseInsensitive]) { view.title = String(html[range]) }
            view.estimatedProgress = 1
            view.navigationDelegate?.webView(view, didCommit: navigation)
            view.navigationDelegate?.webView(view, didFinish: navigation)
        }
    }
    @discardableResult open func loadFileURL(_ url: URL, allowingReadAccessTo folder: URL) -> WKNavigation? {
        let navigation = loadHTMLString((try? String(contentsOf: url, encoding: .utf8)) ?? "", baseURL: url)
        return navigation
    }
    @discardableResult open func reload() -> WKNavigation? {
        reloads?()
        return current
    }
    open func stopLoading() { (isLoading, current) = (false, nil) }
    @discardableResult open func goBack() -> WKNavigation? { nil }
    @discardableResult open func goForward() -> WKNavigation? { nil }

    open func evaluateJavaScript(_ script: String, completionHandler: (@MainActor (Any?, (any Error)?) -> Void)? = nil) {
        SideEffects.reached("WKWebView.evaluateJavaScript", "no JavaScript ran")
        if let completionHandler { Task { completionHandler(nil, WKError(.javaScriptExceptionOccurred)) } }
    }
    open func evaluateJavaScript(_ script: String) async throws -> Any? {
        SideEffects.reached("WKWebView.evaluateJavaScript", "no JavaScript ran")
        throw WKError(.javaScriptExceptionOccurred)
    }

    private func start(_ request: URLRequest, finish: @escaping @MainActor (WKWebView, WKNavigation) -> Void) -> WKNavigation {
        let navigation = WKNavigation()
        (current, isLoading, estimatedProgress, url) = (navigation, true, 0.1, request.url)
        Task { [weak self] in
            guard let self, current === navigation else { return }
            navigationDelegate?.webView(self, decidePolicyFor: WKNavigationAction(request)) { [weak self] policy in
                guard let self, current === navigation else { return }
                guard policy == .allow else { return stopLoading() }
                navigationDelegate?.webView(self, didStartProvisionalNavigation: navigation)
                isLoading = false
                finish(self, navigation)
            }
            if navigationDelegate == nil {
                isLoading = false
                finish(self, navigation)
            }
        }
        return navigation
    }
}

public struct WKError: CustomNSError, Hashable, Sendable {
    public enum Code: Int, Sendable {
        case unknown = 1, webContentProcessTerminated, webViewInvalidated, javaScriptExceptionOccurred, javaScriptResultTypeIsUnsupported
    }
    public let code: Code
    public init(_ code: Code) { self.code = code }
    public static var errorDomain: String { "WKErrorDomain" }
    public var errorCode: Int { code.rawValue }
}
