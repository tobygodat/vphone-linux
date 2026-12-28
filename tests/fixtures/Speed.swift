import CoreData
import SwiftUI

/// One screen for each case of tests/test_vphone_dswift_speed.py. The environment names the case.
struct Root: View {
    var body: some View {
        switch ProcessInfo.processInfo.environment["SPEED_CASE"] {
        case "list": Rows()
        case "grid": Grid()
        case "stack": Stack()
        case "deep": Deep(level: 50)
        case "form": Fields()
        case "text": Words()
        case "screens": Screens()
        case "images": Pictures()
        case "animation": Dots()
        case "objects": Notes().environment(\.managedObjectContext, Store.container.viewContext)
        default: Text("Ready")
        }
    }
}

struct Rows: View {
    @State private var count = 0
    var body: some View {
        List {
            Button("Add") { count += 1 }
            Text("Count \(count)")
            ForEach(0..<1000, id: \.self) { row in
                HStack {
                    Text("Row \(row)")
                    Spacer()
                    Text("\(row * count)")
                }
            }
        }
    }
}

struct Grid: View {
    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())]) {
                ForEach(0..<3000, id: \.self) { cell in
                    Text("Cell \(cell)").frame(height: 60).background(Color.yellow)
                }
            }
        }
    }
}

struct Stack: View {
    @State private var count = 0
    var body: some View {
        ScrollView {
            VStack {
                Button("Add") { count += 1 }
                Text("Count \(count)")
                ForEach(0..<1000, id: \.self) { Text("Line \($0)") }
            }
        }
    }
}

struct Deep: View {
    let level: Int
    @State private var count = 0
    var body: some View {
        VStack(spacing: 0) {
            if level > 0 {
                Deep(level: level - 1)
            } else {
                Button("Add") { count += 1 }
                Text("Count \(count)")
            }
        }
    }
}

final class Settings: ObservableObject {
    @Published var names = Array(repeating: "", count: 100)
    @Published var choices = Array(repeating: false, count: 100)
}

struct Fields: View {
    @StateObject private var settings = Settings()
    var body: some View {
        ScrollView {
            VStack {
                ForEach(0..<100, id: \.self) { row in
                    TextField("Name \(row)", text: $settings.names[row])
                    Toggle("Choice \(row)", isOn: $settings.choices[row])
                }
            }
        }
    }
}

struct Words: View {
    static let words = (0..<1250).map { ["quick", "ferry", "harbors", "of", "lanterns"][$0 * 7 % 5] + " \($0 % 10)" }.joined(separator: " ").prefix(10_000)
    @State private var inset = 0
    var body: some View {
        ScrollView {
            Button("Add") { inset += 1 }
            Text("Inset \(inset)")
            Text(String(Self.words)).padding(.horizontal, CGFloat(inset))
        }
    }
}

struct Screens: View {
    @State private var path: [Int] = []
    var body: some View {
        NavigationStack(path: $path) {
            Screen(number: 0).navigationDestination(for: Int.self) { Screen(number: $0) }
        }
    }
}

struct Screen: View {
    let number: Int
    var body: some View {
        List {
            NavigationLink("Next", value: number + 1)
            ForEach(0..<20, id: \.self) { Text("Line \($0)") }
        }
        .navigationTitle("Screen \(number)")
    }
}

struct Pictures: View {
    @State private var count = 0
    var body: some View {
        ScrollView {
            VStack {
                Button("Add") { count += 1 }
                Text("Count \(count)")
                ForEach(0..<100, id: \.self) { Image("Picture \($0)").resizable().frame(width: 40, height: 40) }
            }
        }
    }
}

struct Dots: View {
    @State private var moved = false
    var body: some View {
        VStack(spacing: 0) {
            Button("Move") { withAnimation(.linear(duration: 1)) { moved.toggle() } }
            ZStack {
                ForEach(0..<100, id: \.self) { dot in
                    Circle().frame(width: 10, height: 10).offset(x: CGFloat(dot), y: moved ? CGFloat(dot * 5) : 0)
                }
            }
        }
    }
}

@objc(Note)
final class Note: NSManagedObject {
    @NSManaged var title: String
    @NSManaged var place: Int64
}

enum Store {
    static let container: NSPersistentContainer = {
        let title = NSAttributeDescription(), place = NSAttributeDescription(), entity = NSEntityDescription(), model = NSManagedObjectModel()
        title.name = "title"
        title.attributeType = .stringAttributeType
        place.name = "place"
        place.attributeType = .integer64AttributeType
        entity.name = "Note"
        entity.managedObjectClassName = "Note"
        entity.properties = [title, place]
        model.entities = [entity]
        let container = NSPersistentContainer(name: "Notes", managedObjectModel: model)
        container.loadPersistentStores { _, error in if let error { fatalError("\(error)") } }
        for number in 0..<2000 {
            let note = NSEntityDescription.insertNewObject(forEntityName: "Note", into: container.viewContext)
            note.setValue("Note \(number)", forKey: "title")
            note.setValue(Int64(number * 7 % 2000), forKey: "place")
        }
        try! container.viewContext.save()
        container.viewContext.reset()
        return container
    }()
}

struct Notes: View {
    @FetchRequest(entity: Store.container.managedObjectModel.entitiesByName["Note"]!, sortDescriptors: [NSSortDescriptor(key: "place", ascending: true)])
    private var notes: FetchedResults<NSManagedObject>
    var body: some View {
        List {
            Text("\(notes.count) notes")
            ForEach(notes, id: \.objectID) { Text($0.value(forKey: "title") as? String ?? "?") }
        }
    }
}
