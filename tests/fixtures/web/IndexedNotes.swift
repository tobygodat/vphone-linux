import AppIntents
import CoreSpotlight
import SwiftUI

struct Note: IndexedEntity {
    static let defaultQuery = Notes()
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Note" }
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "Entry") }
    let id: String
}

struct Notes: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [Note] { identifiers.map(Note.init) }
}

@main struct IndexedNotes: App {
    @State private var status = "Indexing"

    var body: some Scene {
        WindowGroup {
            Text(status).task {
                let index = CSSearchableIndex(name: "local")
                let first = Note(id: "one")
                do {
                    try await index.indexAppEntities([first, Note(id: "two")])
                    try await index.indexAppEntities([first], priority: 1)
                    let item = index._items[EntityIdentifier(for: first).description]
                    if index._items.count == 2 && item?.attributeSet.title == "Entry" {
                        status = "Two local notes"
                    }
                } catch { status = "Failed" }
            }
        }
    }
}
