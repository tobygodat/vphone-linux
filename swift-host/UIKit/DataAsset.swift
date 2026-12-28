@_spi(Resources) import SwiftUI

public typealias NSDataAssetName = String

/// The host doesn't pack data sets from an asset catalog, so none is ever found.
open class NSDataAsset: NSObject, @unchecked Sendable {
    public let name: NSDataAssetName
    public let data = Data()
    public let typeIdentifier = "public.data"

    public convenience init?(name: NSDataAssetName) { self.init(name: name, bundle: .main) }
    public init?(name: NSDataAssetName, bundle: Bundle) {
        onMain { SideEffects.reached("NSDataAsset", "the data set \(name) was not found, because the host packs none") }
        return nil
    }
}
