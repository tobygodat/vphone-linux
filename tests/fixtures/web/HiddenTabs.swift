import SwiftUI

@main struct HiddenTabs: App {
    var body: some Scene {
        WindowGroup { Tabs() }
    }
}

struct Tabs: View {
    @State private var hidden = true

    var body: some View {
        TabView {
            NavigationStack {
                VStack {
                    Button("Hide bar") { hidden = true }
                    Spacer()
                    Button("Show bar") { hidden = false }
                        .padding(.bottom, 20)
                }
                .toolbar(hidden ? .hidden : .automatic, for: .tabBar)
            }
            .tabItem { Text("Inbox") }
            Text("Draft messages")
                .toolbar(.hidden, for: .navigationBar)
                .tabItem { Text("Drafts") }
        }
    }
}
