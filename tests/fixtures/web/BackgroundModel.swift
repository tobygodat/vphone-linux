import Foundation
import SwiftUI

@Observable final class Readings: @unchecked Sendable {
    private let lock = NSLock()
    @ObservationIgnored private var value = 0

    var count: Int {
        access(keyPath: \.count)
        return lock.withLock { value }
    }

    func increment() {
        lock.withLock { withMutation(keyPath: \.count) { value += 1 } }
    }
}

struct Readout: View {
    let readings: Readings

    var body: some View {
        Text("View \(readings.count)")
        Button("Background") { DispatchQueue.global().async { readings.increment() } }
        Button("Main") { readings.increment() }
    }
}

@main struct BackgroundModel: App {
    let scene = Readings()
    let child = Readings()

    var body: some Scene {
        WindowGroup {
            VStack {
                Text("App \(scene.count)")
                Button("Refresh") { DispatchQueue.global().async { scene.increment() } }
                Readout(readings: child)
            }
        }
    }
}
