@_exported import CoreLocation
@_exported import UIKit

/// The span of a region in degrees.
public struct MKCoordinateSpan: Hashable, Sendable {
    public var latitudeDelta: CLLocationDegrees
    public var longitudeDelta: CLLocationDegrees
    public init() { latitudeDelta = 0; longitudeDelta = 0 }
    public init(latitudeDelta: CLLocationDegrees, longitudeDelta: CLLocationDegrees) {
        self.latitudeDelta = latitudeDelta
        self.longitudeDelta = longitudeDelta
    }
}

/// A rectangular region of the map: a centre and a span.
public struct MKCoordinateRegion: Hashable, Sendable {
    public var center: CLLocationCoordinate2D
    public var span: MKCoordinateSpan
    public init() { center = CLLocationCoordinate2D(); span = MKCoordinateSpan() }
    public init(center: CLLocationCoordinate2D, span: MKCoordinateSpan) {
        self.center = center
        self.span = span
    }
    /// A region around a centre by distances in metres, on the WGS 84 ellipsoid as on iOS.
    public init(center: CLLocationCoordinate2D, latitudinalMeters: CLLocationDistance, longitudinalMeters: CLLocationDistance) {
        let latitude = center.latitude * .pi / 180, bend = 1 - eccentricity * sin(latitude) * sin(latitude)
        let across = earthRadius / bend.squareRoot() * max(cos(latitude), 1e-6)
        self.init(center: center, span: MKCoordinateSpan(latitudeDelta: latitudinalMeters / metersPerRadian(latitude) * 180 / .pi,
                                                         longitudeDelta: longitudinalMeters / across * 180 / .pi))
    }
    /// The region a map rectangle covers: its centre, and the latitudes and longitudes between
    /// its corners.
    public init(_ rect: MKMapRect) {
        let topLeft = MKMapPoint(x: rect.origin.x, y: rect.origin.y).coordinate
        let bottomRight = MKMapPoint(x: rect.origin.x + rect.size.width, y: rect.origin.y + rect.size.height).coordinate
        center = MKMapPoint(x: rect.origin.x + rect.size.width / 2, y: rect.origin.y + rect.size.height / 2).coordinate
        span = MKCoordinateSpan(latitudeDelta: abs(topLeft.latitude - bottomRight.latitude),
                                longitudeDelta: abs(bottomRight.longitude - topLeft.longitude))
    }
}

let earthRadius = 6_378_137.0, eccentricity = 0.00669437999014

/// How long a radian to the north is at a latitude.
func metersPerRadian(_ latitude: Double) -> Double {
    earthRadius * (1 - eccentricity) / pow(1 - eccentricity * sin(latitude) * sin(latitude), 1.5)
}
