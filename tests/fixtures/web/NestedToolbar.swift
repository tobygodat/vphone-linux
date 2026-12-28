import SwiftUI

struct NestedToolbar: View {
    @State private var shown = false

    var body: some View {
        NavigationStack {
            NavigationStack {
                Form { Text(shown ? "Details" : "Archive") }
                    .navigationTitle("Filters")
                    .navigationBarTitleDisplayMode(.inline)
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { shown.toggle() } label: { Image(systemName: "info.circle") }
                }
            }
        }
    }
}
