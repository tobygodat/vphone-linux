import SwiftUI

@main struct MarketApp: App {
    var body: some Scene {
        WindowGroup { Market() }
    }
}

struct Market: View {
    @State private var boxes = 1
    @State private var delivery = false
    @State private var name = ""
    @State private var confirmed = false

    private var total: Int { boxes * 24 + (delivery ? 6 : 0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Text("FIELDWORK").font(.headline).bold()
                Spacer()
                Text("FARM SHOP    /    07").font(.caption)
            }
            VStack(alignment: .leading, spacing: 10) {
                Text(confirmed ? "ORDER CONFIRMED" : "SATURDAY HARVEST").font(.caption).bold()
                Text(confirmed ? "See you Saturday!" : "The garden box").font(.largeTitle).bold()
                Text("Sun Gold tomatoes, basil and stone fruit").font(.subheadline)
                Divider()
                HStack {
                    Text("Redwood Farm").bold()
                    Spacer()
                    Text("$24 / box")
                }
            }
            .padding(20)
            .background(confirmed ? .mint : .yellow)
            .cornerRadius(18)

            if confirmed {
                Text("For \(name)").font(.title).bold()
                Text(delivery ? "Delivery · 2–5 pm" : "Pickup · 9 am–noon")
                Text("\(boxes) garden box\(boxes == 1 ? "" : "es")")
            } else {
                HStack {
                    Text("Boxes").bold()
                    Spacer()
                    Button("−") { boxes -= 1 }
                        .accessibilityIdentifier("less").disabled(boxes == 1)
                    Text("\(boxes)").font(.headline)
                    Button("+") { boxes += 1 }
                        .accessibilityIdentifier("more").disabled(boxes == 6)
                }
                Divider()
                Toggle("Local delivery  +$6", isOn: $delivery)
                    .accessibilityIdentifier("delivery")
                Text(delivery ? "Delivery · 2–5 pm" : "Pickup · 9 am–noon")
                    .font(.subheadline).foregroundStyle(.secondary)
                TextField("First name", text: $name)
            }
            Divider()
            HStack {
                Text(confirmed ? "Order total" : "Total").bold()
                Spacer()
                Text("$\(total)").font(.title).bold()
            }
            if confirmed {
                Button("New order") {
                    boxes = 1
                    delivery = false
                    name = ""
                    confirmed = false
                }
            } else {
                Button("Place order") { confirmed = true }
                    .buttonStyle(.borderedProminent).tint(.green)
                    .disabled(name.isEmpty)
            }
        }
        .padding(24)
    }
}
