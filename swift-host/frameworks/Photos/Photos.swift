import Foundation
@_spi(Resources) import SwiftUI
import UIKit

public enum PHAuthorizationStatus: Int, Sendable { case notDetermined, restricted, denied, authorized, limited }
public enum PHAccessLevel: Int, Sendable { case addOnly = 1, readWrite }

public struct PHPhotosError: Error, Hashable, Sendable {
    public enum Code: Int, Sendable { case accessRestricted = 3310, accessUserDenied = 3311 }
    public let code: Code
    public init(_ code: Code) { self.code = code }
    public static let accessRestricted = Code.accessRestricted, accessUserDenied = Code.accessUserDenied
}

extension PHPhotosError: CustomNSError {
    public static var errorDomain: String { "PHPhotosErrorDomain" }
    public var errorCode: Int { code.rawValue }
}

/// What the person has answered: nothing until the app asks, and then no.
private final class Answers: @unchecked Sendable {
    static let shared = Answers()
    private let lock = NSLock()
    private var refused: Set<PHAccessLevel> = []
    func status(_ level: PHAccessLevel) -> PHAuthorizationStatus { lock.withLock { refused.contains(level) ? .denied : .notDetermined } }
    func refuse(_ level: PHAccessLevel) {
        _ = lock.withLock { refused.insert(level) }
        let say: @MainActor @Sendable () -> Void = { SideEffects.reached("PHPhotoLibrary", "access to the photo library is refused") }
        if Thread.isMainThread { MainActor.assumeIsolated(say) } else { DispatchQueue.main.async(execute: say) }
    }
}

/// The person's photo library, to which every app is refused access.
open class PHPhotoLibrary: NSObject, @unchecked Sendable {
    private static let library = PHPhotoLibrary(())
    private init(_: Void) { super.init() }
    open class func shared() -> PHPhotoLibrary { library }

    open class func authorizationStatus() -> PHAuthorizationStatus { authorizationStatus(for: .readWrite) }
    open class func authorizationStatus(for accessLevel: PHAccessLevel) -> PHAuthorizationStatus { Answers.shared.status(accessLevel) }

    /// The answer comes after the call, away from the main thread.
    @preconcurrency open class func requestAuthorization(_ handler: @escaping @Sendable (PHAuthorizationStatus) -> Void) {
        requestAuthorization(for: .readWrite, handler: handler)
    }
    @preconcurrency open class func requestAuthorization(for accessLevel: PHAccessLevel, handler: @escaping @Sendable (PHAuthorizationStatus) -> Void) {
        Answers.shared.refuse(accessLevel)
        DispatchQueue.global().async { handler(.denied) }
    }
    open class func requestAuthorization(for accessLevel: PHAccessLevel) async -> PHAuthorizationStatus {
        Answers.shared.refuse(accessLevel)
        return .denied
    }

    /// Fails without running the changes.
    @preconcurrency open func performChanges(_ changes: @escaping @Sendable () -> Void, completionHandler: (@Sendable (Bool, (any Error)?) -> Void)? = nil) {
        Answers.shared.refuse(.addOnly)
        DispatchQueue.global().async { completionHandler?(false, PHPhotosError(.accessUserDenied)) }
    }
    @preconcurrency open func performChanges(_ changes: @escaping @Sendable () -> Void) async throws {
        Answers.shared.refuse(.addOnly)
        throw PHPhotosError(.accessUserDenied)
    }
    open func performChangesAndWait(_ changes: @escaping () -> Void) throws {
        Answers.shared.refuse(.addOnly)
        throw PHPhotosError(.accessUserDenied)
    }
}
