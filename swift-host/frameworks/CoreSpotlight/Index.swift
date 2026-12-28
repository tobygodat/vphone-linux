@_exported import Foundation
@_spi(Resources) import SwiftUI
import UniformTypeIdentifiers

public let CSSearchableItemActionType = "com.apple.corespotlightitem"
public let CSSearchableItemActivityIdentifier = "kCSSearchableItemActivityIdentifier"
public let CSQueryContinuationActionType = "com.apple.corespotlightquery"
public let CSSearchQueryString = "kCSSearchQueryString"
public let CSActionIdentifier = "CSActionIdentifier"

open class CSSearchableItem: NSObject, @unchecked Sendable {
    open var uniqueIdentifier: String
    open var domainIdentifier: String?
    open var expirationDate: Date! = Date(timeIntervalSinceNow: 30 * 86400)
    open var attributeSet: CSSearchableItemAttributeSet
    open var isUpdate = false
    public init(uniqueIdentifier: String?, domainIdentifier: String?, attributeSet: CSSearchableItemAttributeSet) {
        (self.uniqueIdentifier, self.domainIdentifier, self.attributeSet) = (uniqueIdentifier ?? UUID().uuidString, domainIdentifier, attributeSet)
    }
}

public protocol CSSearchableIndexDelegate: NSObjectProtocol {
    func searchableIndex(_ searchableIndex: CSSearchableIndex, reindexAllSearchableItemsWithAcknowledgementHandler acknowledgementHandler: @escaping () -> Void)
    func searchableIndex(_ searchableIndex: CSSearchableIndex, reindexSearchableItemsWithIdentifiers identifiers: [String],
                         acknowledgementHandler: @escaping () -> Void)
}

/// Takes every item without an error and keeps none, because there is no Spotlight to show them.
open class CSSearchableIndex: NSObject, @unchecked Sendable {
    private static let shared = CSSearchableIndex(name: "default")
    open class func `default`() -> CSSearchableIndex { shared }
    open class func isIndexingAvailable() -> Bool { true }
    open weak var indexDelegate: (any CSSearchableIndexDelegate)?
    public init(name: String) {}

    /// Apple answers on a thread of its own, after the call.
    private func answer(_ completionHandler: (((any Error)?) -> Void)?) {
        guard let completionHandler else { return }
        nonisolated(unsafe) let handler = completionHandler
        DispatchQueue.global().async { handler(nil) }
    }
    private func say() {
        let note = "there is no Spotlight, so nothing can be found there"
        if Thread.isMainThread { MainActor.assumeIsolated { SideEffects.reached("CSSearchableIndex.indexSearchableItems", note) } } else {
            DispatchQueue.main.async { SideEffects.reached("CSSearchableIndex.indexSearchableItems", note) }
        }
    }
    open func indexSearchableItems(_ items: [CSSearchableItem], completionHandler: (((any Error)?) -> Void)? = nil) {
        say()
        answer(completionHandler)
    }
    open func indexSearchableItems(_ items: [CSSearchableItem]) async throws { say() }
    open func deleteSearchableItems(withIdentifiers identifiers: [String], completionHandler: (((any Error)?) -> Void)? = nil) { answer(completionHandler) }
    open func deleteSearchableItems(withIdentifiers identifiers: [String]) async throws {}
    open func deleteSearchableItems(withDomainIdentifiers identifiers: [String], completionHandler: (((any Error)?) -> Void)? = nil) { answer(completionHandler) }
    open func deleteSearchableItems(withDomainIdentifiers identifiers: [String]) async throws {}
    open func deleteAllSearchableItems(completionHandler: (((any Error)?) -> Void)? = nil) { answer(completionHandler) }
    open func deleteAllSearchableItems() async throws {}
}
