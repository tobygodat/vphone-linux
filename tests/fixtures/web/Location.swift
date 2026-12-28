import CoreLocation
import SwiftUI

final class Locator: NSObject, CLLocationManagerDelegate {
    let manager = CLLocationManager()
    var received: [CLLocation] = []
    var update: ((String) -> Void)?

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        precondition(manager.authorizationStatus == .authorizedWhenInUse)
        received.append(contentsOf: locations)
        guard received.count == 2 else { return }
        manager.stopUpdatingLocation()
        precondition(received.allSatisfy { $0.coordinate.latitude == 48.5 && $0.coordinate.longitude == -2.25 })
        update?("Two fixes")
    }
}

@main struct Location: App {
    private let locator = Locator()
    @State private var status = "Not asked"

    var body: some Scene {
        WindowGroup {
            VStack {
                Text(status)
                Button("Locate") {
                    let manager = locator.manager
                    locator.update = { status = $0 }
                    manager.delegate = locator
                    manager.requestWhenInUseAuthorization()
                    if CLLocationManager.locationServicesEnabled() {
                        manager.startUpdatingLocation()
                        manager.requestLocation()
                    } else {
                        precondition(manager.authorizationStatus == .denied && manager.location == nil)
                        status = "No location"
                    }
                }
            }
        }
    }
}
