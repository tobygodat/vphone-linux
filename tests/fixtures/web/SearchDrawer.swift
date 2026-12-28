import SwiftUI

@main struct SearchDrawer: App {
    var body: some Scene {
        WindowGroup {
            TabView {
                SearchPage(placement: .navigationBarDrawer(displayMode: .always))
                    .tabItem { Text("Drawer") }
                SearchPage(placement: .automatic)
                    .tabItem { Text("Automatic") }
            }
        }
    }
}

struct SearchPage: View {
    let placement: SearchFieldPlacement
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List {
                Text(query.isEmpty ? "All books" : "Matches")
                StopSearch()
            }
            .navigationTitle("Library")
            .searchable(text: $query, placement: placement, prompt: "Find books")
        }
    }
}

struct StopSearch: View {
    @Environment(\.dismissSearch) private var dismissSearch
    var body: some View {
        Button("Stop") { dismissSearch() }
    }
}
