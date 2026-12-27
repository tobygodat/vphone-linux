import CoreLocation
import HealthKit
import LocalAuthentication
import MessageUI
import Network
import Security
import SwiftUI
import SystemConfiguration

@main struct StandIns: App {
    @State private var online = "Not asked"
    @State private var saved = "Nothing"
    private let monitor = NWPathMonitor()

    var body: some Scene {
        WindowGroup {
            VStack {
                Text(online)
                Text(saved)
                Button("Ask the network") {
                    monitor.pathUpdateHandler = { path in
                        DispatchQueue.main.async { online = path.status == .satisfied ? "Online" : "Offline" }
                    }
                    monitor.start(queue: .main)
                }
                Button("Save a password") {
                    let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: "ada",
                                               kSecValueData as String: Data("pw".utf8)]
                    saved = SecItemAdd(item as CFDictionary, nil) == errSecSuccess ? "Saved" : "Failed"
                }
                Button("Ask the rest") {
                    let refused = !HKHealthStore.isHealthDataAvailable() && !LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
                        && SCError() == 0
                    CLLocationManager().requestWhenInUseAuthorization()
                    saved = refused ? "Refused" : "Allowed"
                }
                Button("Write mail") { _ = MFMailComposeViewController() }
            }
        }
    }
}
