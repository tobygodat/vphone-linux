import GameController
import SwiftUI

@main struct Controllers: App {
    var body: some Scene {
        WindowGroup { Text(check() ? "No input hardware" : "Connected") }
    }

    func check() -> Bool {
        let names: Set<Notification.Name> = [.GCMouseDidConnect, .GCMouseDidDisconnect,
                                             .GCKeyboardDidConnect, .GCKeyboardDidDisconnect]
        return names.count == 4 && GCMouse.mice().isEmpty && GCMouse.current == nil && GCKeyboard.coalesced == nil
    }
}
