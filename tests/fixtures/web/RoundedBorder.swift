import SwiftUI

@main struct RoundedBorder: App {
    @State private var selected = false

    var body: some Scene {
        WindowGroup {
            VStack(spacing: 16) {
                Button(selected ? "Selected" : "Select") { selected.toggle() }
                    .frame(width: 120, height: 48)
                    .border(Color.red, width: 4, cornerRadius: 12)
                Text("Default width")
                    .frame(width: 120, height: 48)
                    .border(Color.green, cornerRadius: 8)
                Text("Plain")
                    .frame(width: 120, height: 48)
                    .border(Color.blue, width: 4)
            }
        }
    }
}
