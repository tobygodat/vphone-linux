import CoreLocation
import Foundation

/// How the map's camera is placed.
public struct MapCameraPosition: Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case automatic
        case region(MKCoordinateRegion)
        case camera(MapCamera)
    }
    let kind: Kind

    public static var automatic: MapCameraPosition { MapCameraPosition(kind: .automatic) }
    public static func region(_ region: MKCoordinateRegion) -> MapCameraPosition { MapCameraPosition(kind: .region(region)) }
    public static func camera(_ camera: MapCamera) -> MapCameraPosition { MapCameraPosition(kind: .camera(camera)) }
    /// There is no location, so the map always shows the fallback.
    public static func userLocation(followsHeading: Bool = false, fallback: MapCameraPosition) -> MapCameraPosition { fallback }
    public static func item(_ item: MKMapItem, allowsAutomaticPitch: Bool = true) -> MapCameraPosition {
        MapCameraPosition(kind: .region(MKCoordinateRegion(center: item.coordinate, latitudinalMeters: 2000, longitudinalMeters: 2000)))
    }

    public var region: MKCoordinateRegion? {
        switch kind {
        case .region(let r): return r
        case .camera, .automatic: return nil
        }
    }
    public var camera: MapCamera? { if case .camera(let camera) = kind { camera } else { nil } }
    public var followsUserLocation: Bool { false }
    public static func rect(_ rect: MKMapRect) -> MapCameraPosition { .region(MKCoordinateRegion(rect)) }

    /// What the map shows. A camera sees about as far as it is high.
    var shown: MKCoordinateRegion? {
        camera.map { MKCoordinateRegion(center: $0.centerCoordinate, latitudinalMeters: $0.distance, longitudinalMeters: $0.distance) } ?? region
    }
    public var positionedByUser: Bool { false }
}

/// A center and a distance in metres. The drawing leaves out pitch and heading.
public struct MapCamera: Hashable, Sendable {
    public var centerCoordinate: CLLocationCoordinate2D
    public var distance: CLLocationDistance
    public var heading: CLLocationDirection
    public var pitch: Double
    public init(centerCoordinate: CLLocationCoordinate2D, distance: CLLocationDistance, heading: CLLocationDirection = 0, pitch: Double = 0) {
        self.centerCoordinate = centerCoordinate
        self.distance = distance
        self.heading = heading
        self.pitch = pitch
    }
}

