import SwiftData
import SwiftUI

@Model final class Plant {
    @Attribute(.unique) var name: String
    var isThirsty = true
    @Relationship(deleteRule: .cascade, inverse: \Watering.plant) var waterings: [Watering] = []
    init(_ name: String) { self.name = name }
}

@Model final class Watering {
    var liters: Double
    var plant: Plant?
    init(liters: Double) { self.liters = liters }
}

@main struct GreenhouseApp: App {
    var body: some Scene { WindowGroup { Greenhouse() }.modelContainer(for: Plant.self, inMemory: true) }
}

struct Greenhouse: View {
    @Query(sort: \Plant.name) private var plants: [Plant]
    @Query(filter: #Predicate<Plant> { $0.isThirsty }) private var thirsty: [Plant]
    @Query private var waterings: [Watering]
    @Environment(\.modelContext) private var context
    @State private var name = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("New plant", text: $name)
                    Button("Add") {
                        context.insert(Plant(name))
                        try? context.save()
                        name = ""
                    }
                    .disabled(name.isEmpty)
                }
                Section {
                    ForEach(plants) { PlantRow(plant: $0) }
                        .onDelete { for index in $0 { context.delete(plants[index]) } }
                } footer: {
                    Text("\(thirsty.count) thirsty, watered \(waterings.count) times")
                }
            }
            .navigationTitle("Greenhouse")
        }
    }
}

struct PlantRow: View {
    let plant: Plant

    var body: some View {
        HStack {
            Text("\(plant.name): \(plant.waterings.map(\.liters).reduce(0, +).formatted()) l")
            Spacer()
            Button("Water \(plant.name)") {
                plant.waterings.append(Watering(liters: 0.5))
                plant.isThirsty = false
            }
        }
    }
}

#Preview {
    let container = try! ModelContainer(for: Plant.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    container.mainContext.insert(Plant("Fern"))
    return Greenhouse().modelContainer(container)
}
