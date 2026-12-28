import SwiftUI

@main struct Columns: App {
    @State private var open = false

    var body: some Scene {
        WindowGroup {
            TabView {
                NavigationView {
                    List {
                        NavigationLink(isActive: $open) {
                            Text("Entry details")
                                .navigationTitle("Entry")
                        } label: {
                            Text("Open entry")
                        }
                    }
                    .navigationTitle("Journal")
                    Text("Choose an entry")
                }
                .tabItem { Text("Columns") }
                NavigationStack {
                    Text("First row")
                    Text("Second row")
                }
                .tabItem { Text("Stack") }
            }
        }
    }
}
