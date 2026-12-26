import SwiftUI

struct GearRow: View {
    let item: Equipment
    @Binding var log: String
    @State private var packed = false
    @State private var note = ""

    var body: some View {
        VStack {
            Toggle(item.name, isOn: $packed)
                .font(.headline)
                .accessibilityIdentifier("pack-\(item.id)")
            HStack {
                TextField("Packing note", text: $note)
                    .accessibilityIdentifier("note-\(item.id)")
                Spacer()
                Button("Log") { log = "\(item.name): \(note)" }
                    .accessibilityIdentifier("log-\(item.id)")
                    .buttonStyle(.borderedProminent)
                    .disabled(note.isEmpty)
            }
        }
        .padding(14)
        .background(packed ? .mint : .yellow)
        .cornerRadius(16)
    }
}
