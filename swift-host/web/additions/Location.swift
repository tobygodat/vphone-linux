import CoreLocationHost
import Foundation

extension CLLocationManager {
    @MainActor public static func _vphoneSetLocation(latitude: Double, longitude: Double) {
        let position = _CoreLocationHost.Position(latitude: latitude, longitude: longitude, accuracy: 0,
                                                  timestamp: Date().timeIntervalSince1970 * 1000)
        _ = settle(.success(position))
        _CoreLocationHost.locate = { _, update in
            Task { @MainActor in update(.success(position)) }
        }
        _CoreLocationHost.watch = { _, update in
            Task { @MainActor in update(.success(position)) }
            return 1
        }
    }
}
