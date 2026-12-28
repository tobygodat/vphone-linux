import Foundation

@_silgen_name("vphone_report") private func report(_ call: String, _ note: String)

public final class GCMouse {
    private init() {}

    public static func mice() -> [GCMouse] {
        report("GCMouse", "no input hardware is connected")
        return []
    }

    public static var current: GCMouse? { mice().first }
}

public final class GCKeyboard {
    private init() {}

    public static var coalesced: GCKeyboard? {
        report("GCKeyboard", "no input hardware is connected")
        return nil
    }
}

extension Notification.Name {
    public static let GCMouseDidConnect = Self("GCMouseDidConnectNotification")
    public static let GCMouseDidDisconnect = Self("GCMouseDidDisconnectNotification")
    public static let GCKeyboardDidConnect = Self("GCKeyboardDidConnectNotification")
    public static let GCKeyboardDidDisconnect = Self("GCKeyboardDidDisconnectNotification")
}
