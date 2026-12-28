import Foundation
@_spi(Resources) import SwiftUI
@_spi(Resources) import UIKit

@preconcurrency @MainActor public protocol UICloudSharingControllerDelegate: NSObjectProtocol {
    func cloudSharingController(_ csc: UICloudSharingController, failedToSaveShareWithError error: any Error)
    func itemTitle(for csc: UICloudSharingController) -> String?
    func itemThumbnailData(for csc: UICloudSharingController) -> Data?
    func itemType(for csc: UICloudSharingController) -> String?
    func cloudSharingControllerDidSaveShare(_ csc: UICloudSharingController)
    func cloudSharingControllerDidStopSharing(_ csc: UICloudSharingController)
}
extension UICloudSharingControllerDelegate {
    public func itemThumbnailData(for csc: UICloudSharingController) -> Data? { nil }
    public func itemType(for csc: UICloudSharingController) -> String? { nil }
    public func cloudSharingControllerDidSaveShare(_ csc: UICloudSharingController) {}
    public func cloudSharingControllerDidStopSharing(_ csc: UICloudSharingController) {}
}

/// A placeholder that shares nothing. Done closes it.
open class UICloudSharingController: _PlaceholderController {
    public struct PermissionOptions: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let allowPublic = Self(rawValue: 1), allowPrivate = Self(rawValue: 2)
        public static let allowReadOnly = Self(rawValue: 4), allowReadWrite = Self(rawValue: 8)
    }
    open weak var delegate: (any UICloudSharingControllerDelegate)?
    open var availablePermissions: PermissionOptions = []
    public let share: CKShare?

    public init(share: CKShare, container: CKContainer) {
        self.share = share
        super.init(nibName: nil, bundle: nil)
        (placeholder.name, placeholder.detail) = ("Share", "There is no iCloud here")
        placeholder.button = ("Done", { [unowned self] in closeScreen() })
    }
    public required init?(coder: NSCoder) { nil }

    open override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        SideEffects.reached("UICloudSharingController", "nobody can be invited, because there is no iCloud")
    }
}
