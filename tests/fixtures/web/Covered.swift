import SwiftUI

@MainActor @Observable final class Log {
    var events: [String] = []
    /// Sorted, because nothing orders the tasks of different views.
    var tasks: [String] = []
    var text: String { (events + ["|"] + tasks.sorted()).joined(separator: " ") }
}

struct Screen: View {
    let name: String
    let log: Log

    var body: some View {
        Text("Screen \(name)")
            .onAppear { log.events.append("+\(name)") }
            .onDisappear { log.events.append("-\(name)") }
            .task {
                log.tasks.append("task\(name)")
                try? await Task.sleep(for: .seconds(600))
                if Task.isCancelled { log.tasks.append("cancelled\(name)") }
            }
    }
}

struct Main: View {
    @State private var log = Log()
    @State private var path: [Int] = []

    var body: some View {
        Text("Log \(log.text)")
        Button("Clear") { (log.events, log.tasks) = ([], []) }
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
