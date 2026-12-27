import Foundation
import SwiftUI

/// Where a map drew last, for the proxy of the reader around it.
@MainActor final class _VphoneMapPlace {
    fileprivate var geometry: GeometryProxy?
    fileprivate var region = MKCoordinateRegion()
    nonisolated init() {}

    func drew(_ region: MKCoordinateRegion, in geometry: GeometryProxy) { (self.region, self.geometry) = (region, geometry) }

    /// The zoom, the map's origin in world pixels, and its position in the coordinate space.
    fileprivate func layout(in space: some CoordinateSpaceProtocol) -> (zoom: Double, origin: CGPoint, offset: CGPoint)? {
        guard let geometry, geometry.size.width > 0, geometry.size.height > 0 else { return nil }
        let zoom = _MapTiles(region: region, size: geometry.size, items: []).zoom
        let center = _MapTiles.worldPoint(region.center, zoom: zoom)
        let origin = CGPoint(x: center.x - geometry.size.width / 2, y: center.y - geometry.size.height / 2)
        return (zoom, origin, space.coordinateSpace.isLocal ? .zero : geometry.frame(in: space).origin)
    }
}

private struct MapPlaceKey: EnvironmentKey { static var defaultValue: _VphoneMapPlace? { nil } }
extension EnvironmentValues {
    var _vphoneMapPlace: _VphoneMapPlace? {
        get { self[MapPlaceKey.self] }
        set { self[MapPlaceKey.self] = newValue }
    }
}

/// Converts between points on the map and coordinates.
@MainActor public struct MapProxy {
    let place: _VphoneMapPlace

    public func convert(_ point: CGPoint, from space: some CoordinateSpaceProtocol) -> CLLocationCoordinate2D? {
        guard let (zoom, origin, offset) = place.layout(in: space) else { return nil }
        let world = Double(_MapTiles.tileSize) * pow(2, zoom)
        let x = Double(origin.x + point.x - offset.x) / world, y = Double(origin.y + point.y - offset.y) / world
        guard (0...1).contains(y) else { return nil }
        return CLLocationCoordinate2D(latitude: atan(sinh(.pi * (1 - 2 * y))) * 180 / .pi, longitude: x * 360 - 180)
    }

    public func convert(_ coordinate: CLLocationCoordinate2D, to space: some CoordinateSpaceProtocol) -> CGPoint? {
        guard let (zoom, origin, offset) = place.layout(in: space) else { return nil }
        let point = _MapTiles.worldPoint(coordinate, zoom: zoom)
        return CGPoint(x: point.x - origin.x + offset.x, y: point.y - origin.y + offset.y)
    }
}

/// Gives its content a proxy for the map inside it.
public struct MapReader<Content: View>: View {
    @State private var place = _VphoneMapPlace()
    private let content: (MapProxy) -> Content
    public init(@ViewBuilder content: @escaping (MapProxy) -> Content) { self.content = content }
    public var body: some View { content(MapProxy(place: place)).environment(\._vphoneMapPlace, place) }
}
