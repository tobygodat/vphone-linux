import SwiftUI

@MainActor enum Count { static var bodies = 0 }

struct Loose: View {
    let name: String

    var body: some View {
        Text("\(name) one")
        Text("\(name) two")
    }
}

struct Main: View {
    @State private var message = "Loading"
    @State private var built = 0
    @State private var shown = false

    var body: some View {
        let _ = Count.bodies += 1
        Text(message)
            .task { message = await Task.detached { "Ready" }.value }
            .onAppear { built = Count.bodies }
        Text("Built \(built)")
        Button("Sheet") { shown = true }
            .sheet(isPresented: $shown) {
                Loose(name: "Sheet")
                Button("Close") { shown = false }
            }
        NavigationStack {
            Loose(name: "First")
            NavigationLink("Next") { Loose(name: "Second") }
        }
    }
}

@main struct ScreensApp: App {
    var body: some Scene { WindowGroup { Main() } }
}
