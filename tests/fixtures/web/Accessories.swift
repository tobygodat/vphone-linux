import AccessorySetupKit
import CoreBluetooth
import SwiftUI
import UIKit

@main struct Accessories: App {
    @State private var state = "Waiting"
    private let session = ASAccessorySession()

    var body: some Scene {
        WindowGroup {
            Text(state).onAppear {
                let descriptor = ASDiscoveryDescriptor()
                descriptor.bluetoothServiceUUID = CBUUID(string: "180D")
                let item = ASPickerDisplayItem(name: "Monitor", productImage: UIImage(), descriptor: descriptor)
                session.activate(on: .main) { event in
                    guard event.eventType == .invalidated, event.error != nil, event.accessory == nil else { return }
                    session.showPicker(for: [item]) { error in
                        if error != nil && session.accessories.isEmpty { state = "No accessories" }
                    }
                }
            }
        }
    }
}
