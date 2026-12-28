import Foundation
import SwiftUI
import UIKit

public typealias ASPresentationAnchor = UIWindow

public protocol ASWebAuthenticationPresentationContextProviding: NSObjectProtocol {
    @MainActor func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor
}

/// Signing in on a web page. No page is opened.
open class ASWebAuthenticationSession: NSObject, @unchecked Sendable {
    public typealias CompletionHandler = (URL?, (any Error)?) -> Void

    public struct Callback: Hashable, Sendable {
        let scheme: String, host: String?, path: String
        public static func customScheme(_ scheme: String) -> Callback { Callback(scheme: scheme, host: nil, path: "") }
        public static func https(host: String, path: String) -> Callback { Callback(scheme: "https", host: host, path: path) }
        public func matchesURL(_ url: URL) -> Bool {
            url.scheme?.lowercased() == scheme.lowercased() && (host == nil || url.host?.lowercased() == host?.lowercased() && url.path == path)
        }
    }

    private let lock = NSLock()
    private var completion: CompletionHandler?
    private var started = false
    open weak var presentationContextProvider: (any ASWebAuthenticationPresentationContextProviding)?
    open var prefersEphemeralWebBrowserSession = false
    open var additionalHeaderFields: [String: String]?

    public init(url: URL, callbackURLScheme: String?, completionHandler: @escaping CompletionHandler) { completion = completionHandler }
    public init(url: URL, callback: Callback, completionHandler: @escaping CompletionHandler) { completion = completionHandler }

    open var canStart: Bool { lock.withLock { !started } }

    @discardableResult open func start() -> Bool {
        guard lock.withLock({ () -> Bool in defer { started = true }; return !started }) else { return false }
        guard presentationContextProvider != nil else {
            end(.presentationContextNotProvided)
            return false
        }
        say("ASWebAuthenticationSession")
        DispatchQueue.main.async { self.end(.canceledLogin) }
        return true
    }
    open func cancel() { if !canStart { end(.canceledLogin) } }

    private func end(_ code: ASWebAuthenticationSessionError.Code) {
        lock.withLock { () -> CompletionHandler? in defer { completion = nil }; return completion }?(nil, ASWebAuthenticationSessionError(code))
    }
}

@MainActor public struct WebAuthenticationSession {
    public struct BrowserSession: Hashable, Sendable {
        let name: String
        public static let ephemeral = Self(name: "ephemeral"), shared = Self(name: "shared")
    }
    nonisolated init() {}

    public func authenticate(using url: URL, callbackURLScheme: String, preferredBrowserSession: BrowserSession? = nil) async throws -> URL {
        try await authenticate(using: url, callback: .customScheme(callbackURLScheme), preferredBrowserSession: preferredBrowserSession, additionalHeaderFields: [:])
    }
    public func authenticate(using url: URL, callback: ASWebAuthenticationSession.Callback, preferredBrowserSession: BrowserSession? = nil,
                             additionalHeaderFields: [String: String]) async throws -> URL {
        say("webAuthenticationSession")
        await Task.yield()
        throw ASWebAuthenticationSessionError(.canceledLogin)
    }
}

private struct WebSessionKey: EnvironmentKey { static let defaultValue = WebAuthenticationSession() }
extension EnvironmentValues {
    public var webAuthenticationSession: WebAuthenticationSession { self[WebSessionKey.self] }
}
