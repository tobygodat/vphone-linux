import SwiftUI

@main struct TrailApp: App {
    var body: some Scene { WindowGroup { TrailKit() } }
}

struct Equipment {
    let id: String
    let name: String
}

struct TrailKit: View {
    @State private var kit = [
        Equipment(id: "shell", name: "Rain jacket"),
        Equipment(id: "water", name: "Water bottle"),
        Equipment(id: "lamp", name: "Headlamp"),
    ]
    @State private var dry = false
    @State private var log = "No gear logged yet"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("DAY HIKE    /    PACKING LIST").font(.caption).bold().foregroundStyle(.green)
            Text("Trail kit").font(.largeTitle).bold()
            HStack {
                Button("Reverse order") { kit.reverse() }.accessibilityIdentifier("reverse")
                Button(dry ? "Show jacket" : "Hide jacket") { dry.toggle() }
                    .accessibilityIdentifier("filter")
            }
            ForEach(kit.filter { !dry || $0.id != "shell" }, id: \.id) { item in
                GearRow(item: item, log: $log)
            }
            Divider()
            Text(log).font(.headline)
        }
        .padding(20)
    }
}
