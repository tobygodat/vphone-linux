import OSLog
import SwiftUI

@main struct LogValues: App {
    let verified: Bool

    init() {
        let info: [String: Any] = ["doors": 3]
        os_log("Info: %@", info)
        os_log(.info, "%@ at %d%%", [1, 5], 73)
        os_log(.info, "Room \(9, privacy: .public)")
        let store = try? OSLogStore(scope: .currentProcessIdentifier)
        let messages = try? store?.getEntries().map(\.composedMessage)
        verified = messages?.suffix(3) == ["Info: [\"doors\": 3]", "[1, 5] at 73%", "Room 9"]
    }

    var body: some Scene {
        WindowGroup { Text(verified ? "Log verified" : "Wrong entries") }
    }
}
