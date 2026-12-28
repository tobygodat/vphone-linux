import SwiftData
import SwiftUI

@Model final class Entry {
    @Attribute(.unique) let number: Int
    let title: String
    let score: Int?
    let unit = "copies"
    var copies: Int

    init(_ number: Int, _ title: String, score: Int?, copies: Int) {
        self.number = number
        self.title = title
        self.score = score
        self.copies = copies
    }
}

@main struct Library: App {
    @State private var message = "Ready"

    var body: some Scene {
        WindowGroup {
            VStack {
                Text(message)
                Button("Save") {
                    do {
                        let config = ModelConfiguration(isStoredInMemoryOnly: true)
                        let container = try ModelContainer(for: Entry.self, configurations: config)
                        let context = container.mainContext
                        context.insert(Entry(1, "Café", score: nil, copies: 1))
                        context.insert(Entry(2, "River", score: 4, copies: 1))
                        context.insert(Entry(1, "Café", score: nil, copies: 3))
                        try context.save()
                        let reader = ModelContext(container)
                        let books = try reader.fetch(FetchDescriptor<Entry>()).sorted { $0.number < $1.number }
                        precondition(books.count == 2 && books[0].score == nil && books[1].score == 4)
                        message = "\(books[0].title): \(books[0].copies) \(books[0].unit)"
                    } catch { message = "\(error)" }
                }
            }
        }
    }
}
