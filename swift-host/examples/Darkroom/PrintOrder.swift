import SwiftUI

struct PrintOrder: View {
    let negative: Negative
    let printer: String
    @Binding var order: String
    @Binding var lastJob: String
    @State private var copies = 1
    @State private var paper = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(negative.name).font(.title).bold()
            Text("Printing for \(printer)").foregroundStyle(.secondary)
            Divider()
            Text("Copies: \(copies)").font(.headline)
            HStack {
                Button("Remove one") { copies -= 1 }.disabled(copies == 1)
                Button("Add copy") { copies += 1 }
            }
            TextField("Paper finish", text: $paper).textFieldStyle(.roundedBorder)
            Button("Queue prints") {
                order = "\(copies) × \(paper)"
                lastJob = "Last job: \(negative.name) for \(printer)"
            }
            .buttonStyle(.borderedProminent)
            .disabled(paper.isEmpty)
            Text("On file: \(order)").font(.headline)
        }
        .navigationTitle("Proof \(negative.id)")
    }
}
