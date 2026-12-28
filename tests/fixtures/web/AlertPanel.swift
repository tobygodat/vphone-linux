import SwiftUI

@main struct AlertPanel: App {
    var body: some Scene {
        WindowGroup { Alerts() }
    }
}

struct Alerts: View {
    @State private var dark = false
    @State private var unavailable = false
    @State private var retry = false
    @State private var retried = false

    var body: some View {
        ZStack {
            Color.indigo.ignoresSafeArea()
            VStack {
                Button("Dark") { dark = true }
                Button("Request") { unavailable = true }
                Button("Confirm") { retry = true }
                if retried { Text("Retried") }
            }
            .foregroundStyle(.white)
        }
        .preferredColorScheme(dark ? .dark : .light)
        .alert("Unavailable", isPresented: $unavailable) {
        } message: {
            Text("Please try again later.")
        }
        .alert("Try again?", isPresented: $retry) {
            Button("Retry") { retried = true }
        }
    }
}
