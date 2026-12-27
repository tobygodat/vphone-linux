import SwiftUI

struct LapCount: View {
    @State private var laps = 0

    var body: some View {
        VStack {
            Text("Laps: \(laps)")
            Button("Finish lap") { laps += 1 }
        }
    }
}
