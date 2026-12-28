import Foundation
@_spi(Resources) import SwiftUI

public enum LAPolicy: Int, Sendable { case deviceOwnerAuthenticationWithBiometrics = 1, deviceOwnerAuthentication = 2 }
public enum LABiometryType: Int, Sendable {
    case none = 0, touchID = 1, faceID = 2, opticID = 4
}

public let LAErrorDomain = "com.apple.LocalAuthentication"
public struct LAError: CustomNSError, LocalizedError, Hashable, Sendable {
    public enum Code: Int, Sendable {
        case authenticationFailed = -1, userCancel = -2, userFallback = -3, systemCancel = -4, passcodeNotSet = -5
        case biometryNotAvailable = -6, biometryNotEnrolled = -7, biometryLockout = -8, appCancel = -9, invalidContext = -10
        case notInteractive = -1004
        public static func ~= (code: Code, error: any Error) -> Bool { (error as? LAError)?.code == code }
    }
    public let code: Code
    public init(_ code: Code) { self.code = code }

    public static var errorDomain: String { LAErrorDomain }
    public var errorCode: Int { code.rawValue }
    public var errorUserInfo: [String: Any] { errorDescription.map { [NSLocalizedDescriptionKey: $0] } ?? [:] }
    public var errorDescription: String? {
        switch code {
        case .passcodeNotSet: "Passcode not set."
        case .biometryNotEnrolled: "No identities are enrolled."
        case .invalidContext: "The context is invalid."
        default: nil
        }
    }

    public static var authenticationFailed: Code { .authenticationFailed }
    public static var userCancel: Code { .userCancel }
    public static var userFallback: Code { .userFallback }
    public static var systemCancel: Code { .systemCancel }
    public static var passcodeNotSet: Code { .passcodeNotSet }
    public static var biometryNotAvailable: Code { .biometryNotAvailable }
    public static var biometryNotEnrolled: Code { .biometryNotEnrolled }
    public static var biometryLockout: Code { .biometryLockout }
    public static var appCancel: Code { .appCancel }
    public static var invalidContext: Code { .invalidContext }
    public static var notInteractive: Code { .notInteractive }
}

/// An iPhone with Face ID where the person has set up neither a face nor a passcode.
open class LAContext: NSObject, @unchecked Sendable {
    private let lock = NSLock()
    private var asked = false, invalid = false

    open var localizedReason = ""
    open var localizedFallbackTitle: String?
    open var localizedCancelTitle: String?
    open var interactionNotAllowed = false
    open var touchIDAuthenticationAllowableReuseDuration: TimeInterval = 0
    open var evaluatedPolicyDomainState: Data? { nil }
    /// iOS says which kind a device has only after the app has asked for a policy.
    open var biometryType: LABiometryType { lock.withLock { asked ? .faceID : .none } }

    open func invalidate() { lock.withLock { invalid = true } }

    private func refusal(_ policy: LAPolicy, _ call: String) -> LAError {
        let call = "LAContext.\(call)"
        if Thread.isMainThread { MainActor.assumeIsolated { Self.say(call) } } else { DispatchQueue.main.async { Self.say(call) } }
        return lock.withLock {
            asked = true
            if invalid { return LAError(.invalidContext) }
            return LAError(policy == .deviceOwnerAuthentication ? .passcodeNotSet : .biometryNotEnrolled)
        }
    }
    @MainActor private static func say(_ call: String) { SideEffects.reached(call, "no Face ID or passcode is set up, so it fails") }

    open func canEvaluatePolicy(_ policy: LAPolicy, error: UnsafeMutablePointer<NSError?>?) -> Bool {
        let refusal = refusal(policy, "canEvaluatePolicy")
        error?.pointee = refusal as NSError
        return false
    }
    open func evaluatePolicy(_ policy: LAPolicy, localizedReason: String, reply: @escaping @Sendable (Bool, (any Error)?) -> Void) {
        let refusal = refusal(policy, "evaluatePolicy")
        // iOS answers away from the main thread, too.
        DispatchQueue.global().async { reply(false, refusal) }
    }
    open func evaluatePolicy(_ policy: LAPolicy, localizedReason: String) async throws -> Bool {
        throw refusal(policy, "evaluatePolicy")
    }
}
