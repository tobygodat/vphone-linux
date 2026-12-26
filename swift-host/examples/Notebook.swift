import SwiftUI

struct Notebook: View {
    @State private var query = ""
    @State private var notes = ["Cathedral Trail", "Saffron crocus"]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Field notes").font(.largeTitle).bold()
            FilterBar(query: $query)
            ForEach(notes.filter { query.isEmpty || $0.contains(query) }, id: \.self) { note in
                Text(note)
                Divider()
            }
            Button("Save note") {
                notes.append(query)
                query = ""
            }
            .disabled(query.isEmpty || notes.contains(query))
        }
        .padding()
    }
}

struct FilterBar: View {
    @Binding var query: String
    var body: some View {
        TextField("Filter or add", text: $query)
        Button("Clear") { query = "" }
    }
}
