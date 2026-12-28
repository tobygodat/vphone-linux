import Foundation
import SwiftUI

public protocol ASAuthorizationControllerDelegate: NSObjectProtocol {
    @MainActor func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization)
    @MainActor func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: any Error)
}
extension ASAuthorizationControllerDelegate {
    public func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {}
    public func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: any Error) {}
}
public protocol ASAuthorizationControllerPresentationContextProviding: NSObjectProtocol {
    @MainActor func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor
}

/// Asking for an Apple account, a password or a passkey. No request is shown.
@MainActor open class ASAuthorizationController: NSObject {
    public struct RequestOptions: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let preferImmediatelyAvailableCredentials = Self(rawValue: 1)
    }
    public let authorizationRequests: [ASAuthorizationRequest]
    open weak var delegate: (any ASAuthorizationControllerDelegate)?
    open weak var presentationContextProvider: (any ASAuthorizationControllerPresentationContextProviding)?
    private var running = false

    public init(authorizationRequests: [ASAuthorizationRequest]) { self.authorizationRequests = authorizationRequests }

    open func performRequests() { performRequests(options: []) }
    open func performRequests(options: RequestOptions) {
        guard !running else { return }
        running = true
        say("ASAuthorizationController")
        // The controller stays until it has answered, as on an iPhone.
        Task { self.cancel() }
    }
    /// Waits for the person to pick a suggestion of the keyboard, and there is none.
    open func performAutoFillAssistedRequests() { running = true }
    open func cancel() {
        guard running else { return }
        running = false
        delegate?.authorizationController(controller: self, didCompleteWithError: ASAuthorizationError(.canceled))
    }
}

public enum ASAuthorizationResult: @unchecked Sendable {
    case appleID(ASAuthorizationAppleIDCredential), password(ASPasswordCredential)
    case passkeyAssertion(ASAuthorizationPlatformPublicKeyCredentialAssertion)
    case passkeyRegistration(ASAuthorizationPlatformPublicKeyCredentialRegistration)
}

@MainActor public struct AuthorizationController {
    nonisolated init() {}
    public func performRequests(_ requests: [ASAuthorizationRequest]) async throws -> ASAuthorizationResult { try await performRequests(requests, options: []) }
    public func performRequests(_ requests: [ASAuthorizationRequest], options: ASAuthorizationController.RequestOptions) async throws -> ASAuthorizationResult {
        say("authorizationController")
        await Task.yield()
        throw ASAuthorizationError(.canceled)
    }
    public func performRequest(_ request: ASAuthorizationRequest) async throws -> ASAuthorizationResult { try await performRequests([request], options: []) }
    public func performRequest(_ request: ASAuthorizationRequest, options: ASAuthorizationController.RequestOptions) async throws -> ASAuthorizationResult {
        try await performRequests([request], options: options)
    }
}
private struct ControllerKey: EnvironmentKey { static let defaultValue = AuthorizationController() }
extension EnvironmentValues {
    public var authorizationController: AuthorizationController { self[ControllerKey.self] }
}
