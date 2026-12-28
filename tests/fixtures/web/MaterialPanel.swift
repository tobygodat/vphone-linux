import SwiftUI

@main struct MaterialPanel: App {
    var body: some Scene {
        WindowGroup { Panel() }
    }
}

struct Panel: View {
    @State private var dark = false

    var body: some View {
        Color(red: 0, green: 0.2, blue: 0.4)
            .overlay(.ultraThinMaterial)
            .overlay {
                Button(dark ? "Light" : "Dark") { dark.toggle() }
                    .foregroundStyle(.white)
            }
            .frame(width: 224, height: 120)
            .preferredColorScheme(dark ? .dark : .light)
    }
}
