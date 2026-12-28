import SwiftUI
import CoreData

@objc(Shop) public class Shop: NSManagedObject {
    @NSManaged public var title: String?
    @NSManaged public var items: NSSet?
    @NSManaged func addToItems(_ value: Item)
}

extension Item {
    var initial: String { String(name?.first ?? "-") }
}

@MainActor struct Stack {
    static let shared = Stack()
    let container = NSPersistentContainer(name: "Shop")
    init() { container.loadPersistentStores { _, error in if let error { fatalError("\(error)") } } }
}

struct Row: View {
    @ObservedObject var item: Item
    var body: some View {
        Button("\(item.name ?? "") x\(item.count) at \(item.price?.stringValue ?? "none")") {
            item.count += 1
            item.price = NSDecimalNumber(value: (item.price?.doubleValue ?? 0) + 1.5)
        }
    }
}

struct Items: View {
    @Environment(\.managedObjectContext) private var context
    @FetchRequest(sortDescriptors: [NSSortDescriptor(keyPath: \Item.name, ascending: true)]) private var items: FetchedResults<Item>
    @FetchRequest(entity: Item.entity(), sortDescriptors: [], predicate: NSPredicate(format: "count > %d", 1)) private var many: FetchedResults<Item>
    @SectionedFetchRequest(sectionIdentifier: \Item.initial, sortDescriptors: [SortDescriptor(\Item.name)]) private var groups: SectionedFetchResults<String, Item>
    @State private var note = ""
    @State private var told = 0

    var body: some View {
        List {
            Text("\(items.count) items, \(many.count) many")
            Text(note)
            Text("told \(told)")
            ForEach(items) { Row(item: $0) }.onDelete { places in places.map { items[$0] }.forEach(context.delete) }
            Button("Add") {
                let item = Item(context: context)
                item.name = ["pear", "apple", "fig"][items.count]
                note = "still \(items.count)"
                try? context.save()
            }
            Button("Only apples") { items.nsPredicate = NSPredicate(format: "name BEGINSWITH %@", "a") }
            Button("Reverse") { items.nsSortDescriptors = [NSSortDescriptor(key: "name", ascending: false)] }
            ForEach(groups) { group in Text("\(group.id): \(group.count)") }
            Button("Undo") { items.first?.name = "kiwi"; context.rollback() }
            Button("Shop") {
                let shop = Shop(context: context)
                shop.title = "s"
                items.forEach(shop.addToItems)
                note = "\(shop.items?.count ?? 0) in shop, \(items.first?.shop?.title ?? "none")"
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSManagedObjectContextObjectsDidChange, object: context)) { _ in told += 1 }
    }
}

@main struct ShoppingApp: App {
    var body: some Scene {
        WindowGroup { Items().environment(\.managedObjectContext, Stack.shared.container.viewContext) }
    }
}
