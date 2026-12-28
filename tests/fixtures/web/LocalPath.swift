import Network
import SwiftUI
import SystemConfiguration

@main struct LocalPath: App {
    @State private var status = "Checking"

    var body: some Scene {
        WindowGroup {
            Text(status).task {
                let host = SCNetworkReachabilityCreateWithName(nil, "feed.example")!
                var flags = SCNetworkReachabilityFlags()
                precondition(SCNetworkReachabilityGetFlags(host, &flags))
                let path = NWPathMonitor().currentPath
                precondition(flags.contains(.reachable) == (path.status == .satisfied))
                guard flags.contains(.reachable) else {
                    status = "Offline"
                    return
                }
                do {
                    let (data, _) = try await URLSession.shared.data(from: URL(string: "https://feed.example/news")!)
                    status = String(decoding: data, as: UTF8.self)
                } catch {
                    status = "No stories"
                }
            }
        }
    }
}
