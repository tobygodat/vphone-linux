import CoreData
import SwiftUI

struct Refused: Error {}

@MainActor private func store(_ name: String, rows: Int) -> NSPersistentContainer {
    let field = NSAttributeDescription()
    field.name = "name"
    field.attributeType = .stringAttributeType
    field.isOptional = true
    let entity = NSEntityDescription()
    entity.name = "Item"
    entity.properties = [field]
    let model = NSManagedObjectModel()
    model.entities = [entity]
    let container = NSPersistentContainer(name: name, managedObjectModel: model)
    let description = NSPersistentStoreDescription()
    description.type = NSInMemoryStoreType
    container.persistentStoreDescriptions = [description]
    container.loadPersistentStores { _, error in if let error { fatalError("\(error)") } }
    for _ in 0..<rows { NSEntityDescription.insertNewObject(forEntityName: "Item", into: container.viewContext) }
    try! container.viewContext.save()
    return container
}

@MainActor private let one = store("One", rows: 1)
@MainActor private let two = store("Two", rows: 2)

private func rows() -> Int { (try? NSFetchRequest<NSManagedObject>(entityName: "Item").execute().count) ?? -1 }

struct Running: View {
    @Environment(\.managedObjectContext) private var context
    @State private var shown = ""

    var body: some View {
        VStack {
            Text("Rows \(shown)")
            Button("Perform") {
                var found = [Int]()
                one.viewContext.perform { found.append(rows()) }
                two.viewContext.perform { found.append(rows()) }
                context.perform { found.append(rows()) }
                shown = "\(found)"
            }
            Button("Nest") {
                var found = [Int]()
                one.viewContext.performAndWait {
                    found.append(rows())
                    two.viewContext.performAndWait { found.append(rows()) }
                    found.append(rows())
                    try? two.viewContext.performAndWait { throw Refused() }
                    found.append(rows())
                }
                shown = "\(found)"
            }
            Button("Background") {
                var found = [Int]()
                one.performBackgroundTask { _ in found.append(rows()) }
                two.newBackgroundContext().performAndWait { found.append(rows()) }
                shown = "\(found)"
            }
            Button("Async") {
                Task {
                    let first = await one.viewContext.perform { rows() }
                    let second = await two.performBackgroundTask { _ in rows() }
                    shown = "later \([first, second])"
                }
            }
        }
    }
}

@main struct RunningApp: App {
    init() { _ = (one, two) }
    var body: some Scene { WindowGroup { Running().environment(\.managedObjectContext, one.viewContext) } }
}
