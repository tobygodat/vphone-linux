import SwiftUI

struct GridChips: View {
    @State private var selected = "Archive"

    var body: some View {
        NavigationStack {
            List {
                ScrollView(.horizontal) {
                    LazyHGrid(rows: [GridItem(.flexible())]) {
                        ForEach(0..<8) { i in
                            Button("Topic \(i)") { selected = "Selected \(i)" }
                                .buttonStyle(.plain)
                                .padding(8)
                                .background(.orange, in: Capsule())
                        }
                    }
                    .padding(.horizontal)
                    .padding(.top, 8)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .background(Color(red: 0.8, green: 1, blue: 1))
                .padding(-16)
                Text(selected)
            }
            .listStyle(.plain)
            .navigationTitle("Posts")
        }
    }
}
