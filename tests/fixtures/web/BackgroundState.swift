import SwiftUI
import Foundation

@main struct BackgroundState: App {
    var body: some Scene { WindowGroup { Counter() } }
}

struct Counter: View {
    @State private var count = 0

    var body: some View {
        VStack {
            Text("Count: \(count)")
            Button("Main") { count += 1 }
            Button("Queue") {
                let state = _count
                DispatchQueue.global().async {
                    state.wrappedValue += 1
                    state.wrappedValue += 1
                }
            }
            Button("Detached") {
                let binding = $count
                Task.detached {
                    binding.wrappedValue += 1
                }
            }
        }
    }
}
