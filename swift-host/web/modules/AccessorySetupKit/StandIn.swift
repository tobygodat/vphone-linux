import CoreBluetooth
import Foundation
import UIKit

@_silgen_name("vphone_report") private func report(_ call: String, _ note: String)

public final class ASDiscoveryDescriptor {
    public var bluetoothServiceUUID: CBUUID?
    public init() {}
}

public final class ASPickerDisplayItem {
    public let name: String
    public let productImage: UIImage
    public let descriptor: ASDiscoveryDescriptor

    public init(name: String, productImage: UIImage, descriptor: ASDiscoveryDescriptor) {
        self.name = name
        self.productImage = productImage
        self.descriptor = descriptor
    }
}

public struct ASAccessory: Sendable {
    public let bluetoothIdentifier: UUID?
    public let displayName: String
}

public enum ASAccessoryEventType: Sendable {
    case activated, invalidated, pickerDidPresent, pickerDidDismiss, accessoryAdded, accessoryChanged, accessoryRemoved
}

public struct ASAccessoryEvent: Sendable {
    public let eventType: ASAccessoryEventType
    public let accessory: ASAccessory?
    public let error: (any Error)?
}

public final class ASAccessorySession: Sendable {
    private enum SetupError: Error { case unavailable }
    public var accessories: [ASAccessory] { [] }
    public init() {}

    public func activate(on queue: DispatchQueue, eventHandler: @escaping @Sendable (ASAccessoryEvent) -> Void) {
        report("ASAccessorySession", "accessory setup is unavailable")
        queue.async {
            eventHandler(ASAccessoryEvent(eventType: .invalidated, accessory: nil, error: SetupError.unavailable))
        }
    }

    public func invalidate() {}

    public func showPicker(for displayItems: [ASPickerDisplayItem], completionHandler: @escaping @Sendable ((any Error)?) -> Void) {
        report("ASAccessorySession.showPicker", "there is no accessory picker")
        DispatchQueue.main.async { completionHandler(SetupError.unavailable) }
    }

    public func removeAccessory(_ accessory: ASAccessory, completionHandler: @escaping @Sendable ((any Error)?) -> Void) {
        report("ASAccessorySession.removeAccessory", "there are no paired accessories")
        DispatchQueue.main.async { completionHandler(SetupError.unavailable) }
    }
}
