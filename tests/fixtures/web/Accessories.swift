import AccessorySetupKit
import CoreBluetooth
import SwiftUI
import UIKit

@main struct Accessories: App {
    @State private var state = "Waiting"
    private let session = ASAccessorySession()

    var body: some Scene {
        WindowGroup {
            Text(state).task {
                let descriptor = ASDiscoveryDescriptor()
                descriptor.bluetoothServiceUUID = CBUUID(string: "180D")
                let item = ASPickerDisplayItem(name: "Monitor", productImage: UIImage(), descriptor: descriptor)
                let event = await withCheckedContinuation { continuation in
                    session.activate(on: .main) { continuation.resume(returning: $0) }
                }
                guard event.eventType == .invalidated, event.error != nil, event.accessory == nil else { return }
                let rejected = await withCheckedContinuation { continuation in
                    session.showPicker(for: [item]) { continuation.resume(returning: $0 != nil) }
                }
                session.invalidate()
                if rejected && session.accessories.isEmpty { state = "No accessories" }
            }
        }
    }
}
