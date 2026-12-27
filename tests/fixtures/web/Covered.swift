import SwiftUI

@MainActor @Observable final class Log {
    var events: [String] = []
    var text: String { events.joined(separator: " ") }
}

struct Screen: View {
    let name: String
    let log: Log

    var body: some View {
        Text("Screen \(name)")
            .onAppear { log.events.append("+\(name)") }
            .onDisappear { log.events.append("-\(name)") }
            .task {
                log.events.append("task\(name)")
                try? await Task.sleep(for: .seconds(600))
                if Task.isCancelled { log.events.append("cancelled\(name)") }
            }
    }
}

struct Main: View {
    @State private var log = Log()
    @State private var path: [Int] = []

    var body: some View {
        Text("Log \(log.text)")
        Button("Clear") { log.events = [] }
        Button("Two") { path = [1, 2] }
        Button("None") { path = [] }
        NavigationStack(path: $path) {
            VStack {
                Screen(name: "R", log: log)
                NavigationLink("Next", value: 1)
            }
            .navigationDestination(for: Int.self) { Screen(name: "\($0)", log: log) }
        }
    }
}

@main struct CoveredApp: App {
    var body: some Scene { WindowGroup { Main() } }
}
