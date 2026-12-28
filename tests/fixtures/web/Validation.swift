import Foundation
import SwiftUI

@main struct Validation: App {
    private let format = NSPredicate(format: "SELF MATCHES %@", "[A-Z]+'[a-z]+")
    private let block = NSPredicate { value, _ in value as? String == "ready" }

    var body: some Scene {
        WindowGroup {
            VStack {
                Text(format.evaluate(with: "D'arcy") ? "Accepted" : "Missed")
                Text(format.evaluate(with: "D'arcy!") ? "Partial" : "Rejected")
                Text(block.evaluate(with: "ready") ? "Ready" : "Not ready")
            }
        }
    }
}
