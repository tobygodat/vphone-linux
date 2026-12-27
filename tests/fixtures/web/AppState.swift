import SwiftUI

@MainActor @Observable final class Log { var count = 0 }
@MainActor final class Store: ObservableObject { @Published var count = 0 }

struct Child: View {
    let given: Int
    @State private var own = 0

    var body: some View {
        Text("Given \(given), own \(own)")
        Button("Add own") { own += 1 }
    }
}

@main struct AppState: App {
    @State private var plain = 0
    @State private var log = Log()
    @StateObject private var store = Store()

    var body: some Scene {
        WindowGroup {
            Text("State \(plain)")
            Text("Observed \(log.count)")
            Text("Published \(store.count)")
            if plain > 1 { Text("More than one") }
            Child(given: plain)
            Button("Add state") { plain += 1 }
            Button("Add observed") { log.count += 1 }
            Button("Add published") { store.count += 1 }
        }
    }
}
