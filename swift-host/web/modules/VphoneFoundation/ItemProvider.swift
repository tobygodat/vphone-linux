import Foundation
import WebFoundation

extension NSItemProvider {
    public nonisolated(nonsending) func loadItem(forTypeIdentifier typeIdentifier: String,
                                                options: [AnyHashable: Any]? = nil) async throws -> any NSSecureCoding {
        var item: (any NSSecureCoding)?
        var failure: Error?
        loadItem(forTypeIdentifier: typeIdentifier, options: options) { value, error in
            item = value.flatMap { $0 as AnyObject as? any NSSecureCoding }
            failure = error
        }
        if let failure { throw failure }
        guard let item else { throw NSError(domain: "NSItemProviderErrorDomain", code: -1000) }
        return item
    }
}
