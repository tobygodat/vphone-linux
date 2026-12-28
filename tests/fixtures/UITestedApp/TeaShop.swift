import SwiftUI

@main struct TeaShop: App {
    var body: some Scene {
        WindowGroup {
            TabView {
                Teas().tabItem { Label("Teas", systemImage: "leaf") }
                Order().tabItem { Label("Order", systemImage: "cart") }
            }
        }
    }
}

struct Teas: View {
    @State private var teas = ProcessInfo.processInfo.arguments.contains("--empty") ? [] : ["Assam", "Ceylon", "Darjeeling"]
    @State private var leaving: String?
    @State private var isAdding = false
    @State private var isLate = false

    var body: some View {
        NavigationStack {
            List {
                Section("Black") {
                    ForEach(teas, id: \.self) { tea in
                        NavigationLink(tea) { Text("About \(tea)").navigationTitle(tea) }
                            .swipeActions { Button("Delete", role: .destructive) { leaving = tea } }
                    }
                }
                if let shop = ProcessInfo.processInfo.environment["SHOP"] { Text(shop).accessibilityIdentifier("shop") }
                if isLate { Text("Late") }
                ForEach(1..<40) { Text("Cup \($0)") }
            }
            .navigationTitle("Teas")
            .toolbar { Button("Add") { isAdding = true } }
            .alert("Delete Tea?", isPresented: .constant(leaving != nil)) {
                Button("Delete", role: .destructive) { teas.removeAll { $0 == leaving }; leaving = nil }
                Button("Cancel", role: .cancel) { leaving = nil }
            }
            .sheet(isPresented: $isAdding) { NewTea { teas.append($0); isAdding = false } }
            .task {
                try? await Task.sleep(for: .milliseconds(300))
                isLate = true
            }
        }
    }
}

struct NewTea: View {
    @State private var name = ""
    let save: (String) -> Void
    var body: some View {
        NavigationStack {
            Form { TextField("Name", text: $name) }
                .navigationTitle("New Tea")
                .toolbar { Button("Save") { save(name) }.disabled(name.isEmpty) }
        }
    }
}

struct Order: View {
    @State private var isGift = false
    @State private var way = "Hot"
    @State private var warmth = 0.5
    var body: some View {
        Form {
            Toggle("Gift", isOn: $isGift)
            Picker("Way", selection: $way) { Text("Hot").tag("Hot"); Text("Iced").tag("Iced") }.pickerStyle(.segmented)
            Slider(value: $warmth) { Text("Warmth") }
            Text("\(way), \(Int(warmth * 100))").accessibilityIdentifier("summary")
        }
    }
}
