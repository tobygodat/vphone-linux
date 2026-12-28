import Foundation
import UIKit

public enum PHAssetResourceType: Int, Sendable {
    case photo = 1, video, audio, alternatePhoto, fullSizePhoto, fullSizeVideo, adjustmentData, adjustmentBasePhoto, pairedVideo
}

open class PHAssetResourceCreationOptions: NSObject {
    open var originalFilename: String?
    open var uniformTypeIdentifier: String?
    open var shouldMoveFile = false
    public override init() { super.init() }
}

/// A change to the library. Apps make them inside `performChanges`, which never runs here.
open class PHAssetChangeRequest: NSObject {
    open var creationDate: Date?
    open var isFavorite = false
    open var isHidden = false
    override init() { super.init() }

    open class func creationRequestForAsset(from image: UIImage) -> Self { made() }
    @discardableResult open class func creationRequestForAssetFromImage(atFileURL fileURL: URL) -> Self? { made() }
    @discardableResult open class func creationRequestForAssetFromVideo(atFileURL fileURL: URL) -> Self? { made() }
    class func made<Request: PHAssetChangeRequest>() -> Request { fatalError("Photos: change requests can only be made inside performChanges") }
}

open class PHAssetCreationRequest: PHAssetChangeRequest {
    open class func forAsset() -> Self { made() }
    open func addResource(with type: PHAssetResourceType, data: Data, options: PHAssetResourceCreationOptions?) {}
    open func addResource(with type: PHAssetResourceType, fileURL: URL, options: PHAssetResourceCreationOptions?) {}
}
