import AppIntents
import CoreSpotlight

@_silgen_name("vphone_report") private func reportIndex(_ call: String, _ note: String)

extension CSSearchableIndex {
    public func indexAppEntities(_ entities: [some IndexedEntity], priority: Int = 0) async throws {
        reportIndex("CSSearchableIndex.indexAppEntities", "in-memory only, no system index or ranking")
        let items = entities.map { entity in
            let id = EntityIdentifier(for: entity)
            return CSSearchableItem(uniqueIdentifier: id.description, domainIdentifier: id.entityType,
                                    attributeSet: entity.attributeSet)
        }
        try await indexSearchableItems(items)
    }
}
