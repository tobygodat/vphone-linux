import Foundation
import SwiftData
import SwiftUI

@Model final class Bookmark {
    var title: String
    init(title: String) { self.title = title }
}

@main struct SavedStore: App {
    @State private var message = "Empty"

    static func open() throws -> ModelContainer {
        try ModelContainer(for: Bookmark.self, configurations: ModelConfiguration("../📚"))
    }

    init() {
        if CommandLine.arguments.contains("--read-back") {
            do {
                let store = try Self.open()
                let books = try store.mainContext.fetch(FetchDescriptor<Bookmark>())
                exit(books.map(\.title) == ["Orchards"] ? 0 : 2)
            } catch { exit(3) }
        }
    }

    var body: some Scene {
        WindowGroup {
            VStack {
                Text(message)
                Button("Save and reopen") {
                    do {
                        let store = try Self.open()
                        let count = try store.mainContext.fetchCount(FetchDescriptor<Bookmark>())
                        precondition(count == 0)
                        store.mainContext.insert(Bookmark(title: "Orchards"))
                        try store.mainContext.save()
                        let child = Process()
                        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
                        child.arguments = ["--read-back"]
                        try child.run()
                        child.waitUntilExit()
                        message = child.terminationStatus == 0 ? "Found Orchards" : "Not found"
                    } catch { message = "\(error)" }
                }
            }
        }
    }
}
