import CoreData
import SwiftUI

final class Item: NSManagedObject, Identifiable {
    @NSManaged var name: String?
    @NSManaged var done: Bool
}

final class Visit: NSManagedObject {
    @NSManaged var note: String?
}

@MainActor let context: NSManagedObjectContext = {
    func field(_ name: String, _ type: NSAttributeType) -> NSAttributeDescription {
        let field = NSAttributeDescription()
        field.name = name
        field.attributeType = type
        field.isOptional = true
        return field
    }
    func entity(_ type: NSManagedObject.Type, _ fields: [NSAttributeDescription]) -> NSEntityDescription {
        let entity = NSEntityDescription()
        entity.name = "\(type)"
        entity.managedObjectClassName = NSStringFromClass(type)
        entity.properties = fields
        return entity
    }
    let model = NSManagedObjectModel()
    model.entities = [entity(Item.self, [field("name", .stringAttributeType), field("done", .booleanAttributeType)]),
                      entity(Visit.self, [field("note", .stringAttributeType)])]
    let container = NSPersistentContainer(name: "Fetches", managedObjectModel: model)
    let store = NSPersistentStoreDescription()
    store.type = NSInMemoryStoreType
    container.persistentStoreDescriptions = [store]
    container.loadPersistentStores { _, error in if let error { fatalError("\(error)") } }
    let item = Item(context: container.viewContext)
    item.done = false
    item.name = "Milk"
    try! container.viewContext.save()
    return container.viewContext
}()

struct Row: View {
    @ObservedObject var item: Item
    @State private var visit = Visit(context: context)

    var body: some View { Text("Row \(item.name ?? "none")") }
}

struct Lists: View {
    @FetchRequest private var open: FetchedResults<Item>

    init() {
        let request = NSFetchRequest<Item>(entityName: "Item")
        request.predicate = NSPredicate(format: "done == NO")
        request.sortDescriptors = [NSSortDescriptor(key: "name", ascending: true)]
        _open = FetchRequest(fetchRequest: request)
    }

    var body: some View {
        VStack {
            Text("Open \(open.map { $0.name ?? "none" }.joined(separator: ", "))")
            ForEach(open) { Row(item: $0) }
            Button("Add") {
                let item = Item(context: context)
                item.done = false
                item.name = "Bread"
            }
            Button("Rename") { open.first?.name = "Butter" }
            Button("Finish") { open.first?.done = true }
            Button("Delete") { open.first.map(context.delete) }
            Button("Reopen") {
                let all = try? context.fetch(NSFetchRequest<Item>(entityName: "Item"))
                all?.first { $0.done }?.done = false
            }
        }
    }
}

@main struct Fetches: App {
    var body: some Scene {
        WindowGroup { Lists().environment(\.managedObjectContext, context) }
    }
}
