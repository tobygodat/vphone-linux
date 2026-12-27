import SwiftUI

@main struct Darkroom: App {
    var body: some Scene { WindowGroup { ContactSheet() } }
}

struct Negative: Identifiable {
    let id: Int
    let name: String
}

struct ContactSheet: View {
    private let roll = [
        Negative(id: 12, name: "Harbor fog"),
        Negative(id: 18, name: "Night ferry"),
    ]
    @State private var printer = ""
    @State private var lastJob = "Queue empty"

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("ROLL 04    /    SILVER GELATIN").font(.caption).bold().foregroundStyle(.green)
                TextField("Your name", text: $printer).textFieldStyle(.roundedBorder)
                List(roll) { negative in
                    FrameRow(negative: negative, printer: printer, lastJob: $lastJob)
                }
                Divider()
                Text(lastJob).font(.headline)
            }
            .navigationTitle("Contact sheet")
        }
        .padding(20)
    }
}

struct FrameRow: View {
    let negative: Negative
    let printer: String
    @Binding var lastJob: String
    @State private var order = "No prints"

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Frame \(negative.id)  ·  \(order)").font(.subheadline)
            NavigationLink {
                PrintOrder(negative: negative, printer: printer, order: $order, lastJob: $lastJob)
            } label: {
                Text(negative.name)
            }
            .disabled(printer.isEmpty)
        }
        .padding(14)
        .background(order == "No prints" ? .white : .mint)
        .cornerRadius(16)
    }
}
