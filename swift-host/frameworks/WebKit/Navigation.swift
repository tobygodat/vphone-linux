import Foundation
import FoundationNetworking
import UIKit

@preconcurrency @MainActor open class WKNavigation: NSObject {}

public enum WKNavigationType: Int, Sendable { case linkActivated, formSubmitted, backForward, reload, formResubmitted, other = -1 }
public enum WKNavigationActionPolicy: Int, Sendable { case cancel, allow, download }
public enum WKNavigationResponsePolicy: Int, Sendable { case cancel, allow, download }

@preconcurrency @MainActor open class WKFrameInfo: NSObject {
    public let isMainFrame: Bool
    public let request: URLRequest
    public private(set) weak var webView: WKWebView?
    init(isMainFrame: Bool, request: URLRequest, webView: WKWebView?) { (self.isMainFrame, self.request, self.webView) = (isMainFrame, request, webView) }
}

@preconcurrency @MainActor open class WKNavigationAction: NSObject {
    public let navigationType: WKNavigationType
    public let request: URLRequest
    public let sourceFrame: WKFrameInfo
    public let targetFrame: WKFrameInfo?
    public let shouldPerformDownload = false
    init(_ type: WKNavigationType, _ request: URLRequest, in frame: WKFrameInfo) {
        (navigationType, self.request, sourceFrame, targetFrame) = (type, request, frame, frame)
    }
}

/// The host never makes one, because no server answers.
@preconcurrency @MainActor open class WKNavigationResponse: NSObject {
    public let isForMainFrame: Bool
    public let response: URLResponse
    public let canShowMIMEType: Bool
    init(isForMainFrame: Bool, response: URLResponse, canShowMIMEType: Bool) {
        (self.isForMainFrame, self.response, self.canShowMIMEType) = (isForMainFrame, response, canShowMIMEType)
    }
}

@preconcurrency @MainActor open class WKBackForwardListItem: NSObject {
    public let url: URL
    public let initialURL: URL
    public internal(set) var title: String?
    let page: Page
    init(_ page: Page, at url: URL) { (self.page, self.url, initialURL, title) = (page, url, url, page.title) }
}

@preconcurrency @MainActor open class WKBackForwardList: NSObject {
    var items: [WKBackForwardListItem] = []
    var index = -1
    open var currentItem: WKBackForwardListItem? { item(at: 0) }
    open var backItem: WKBackForwardListItem? { item(at: -1) }
    open var forwardItem: WKBackForwardListItem? { item(at: 1) }
    open var backList: [WKBackForwardListItem] { Array(items.prefix(max(index, 0))) }
    open var forwardList: [WKBackForwardListItem] { Array(items.dropFirst(index + 1)) }
    open func item(at offset: Int) -> WKBackForwardListItem? { items.indices.contains(index + offset) ? items[index + offset] : nil }

    func add(_ item: WKBackForwardListItem) {
        items = items.prefix(index + 1) + [item]
        index = items.count - 1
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
    public var errorUserInfo: [String: Any] {
        [NSLocalizedDescriptionKey: code == .javaScriptExceptionOccurred ? "A JavaScript exception occurred" : "An unknown error occurred"]
    }
    public static let unknown = Code.unknown, webContentProcessTerminated = Code.webContentProcessTerminated
    public static let webViewInvalidated = Code.webViewInvalidated, javaScriptExceptionOccurred = Code.javaScriptExceptionOccurred
    public static let javaScriptResultTypeIsUnsupported = Code.javaScriptResultTypeIsUnsupported
}

/// An app writes one of the three ways to decide. Each falls back on the next, and the last one allows everything.
@preconcurrency @MainActor public protocol WKNavigationDelegate: AnyObject {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, preferences: WKWebpagePreferences,
                 decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void)
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void)
    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void)
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!)
    func webView(_ webView: WKWebView, didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!)
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error)
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!)
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!)
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error)
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView)
}
extension WKNavigationDelegate {
    public func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, preferences: WKWebpagePreferences,
                        decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
        Task { decisionHandler(await self.webView(webView, decidePolicyFor: navigationAction), preferences) }
    }
    public func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        await withCheckedContinuation { answer in
            self.webView(webView, decidePolicyFor: navigationAction) { answer.resume(returning: $0) }
        }
    }
    public func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(.allow)
    }
    public func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        decisionHandler(.allow)
    }
    public func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {}
    public func webView(_ webView: WKWebView, didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!) {}
    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {}
    public func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {}
    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {}
    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {}
    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {}
}

@preconcurrency @MainActor open class WKWindowFeatures: NSObject {}

/// Pages open windows and alerts through this. No page does here.
@preconcurrency @MainActor public protocol WKUIDelegate: AnyObject {}
