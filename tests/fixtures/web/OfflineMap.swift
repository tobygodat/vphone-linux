import MapKit
import SwiftUI

@main struct OfflineMap: App {
    var body: some Scene {
        WindowGroup {
            MapPanel()
        }
    }
}

struct MapPanel: View {
    @State private var region = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 47, longitude: 5),
        span: MKCoordinateSpan(latitudeDelta: 1, longitudeDelta: 1)
    )
    @State private var annotated = false

    var body: some View {
        VStack {
            if annotated {
                Map(initialPosition: .region(region)) {
                    Marker("Trailhead", coordinate: region.center)
                }
                .frame(width: 300, height: 220)
            } else {
                Map(coordinateRegion: $region)
                    .frame(width: 300, height: 220)
            }
            Button("Add marker") { annotated = true }
        }
    }
}
