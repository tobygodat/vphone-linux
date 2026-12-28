import SwiftUI

/// Where a map and its reader are on the screen, and what part of the world the map shows.
@MainActor final class MapPlace {
    fileprivate var map = CGRect.zero, reader = CGRect.zero, area: MKMapRect?

    /// The part of the map's frame that shows exactly the area.
    fileprivate func shown(_ area: MKMapRect) -> CGRect {
        let scale = min(map.width / area.width, map.height / area.height), size = CGSize(width: area.width * scale, height: area.height * scale)
        return CGRect(x: map.midX - size.width / 2, y: map.midY - size.height / 2, width: size.width, height: size.height)
    }
    fileprivate func origin(_ space: CoordinateSpace) -> CGPoint? { space.isGlobal ? .zero : space.isLocal ? reader.origin : nil }
}

/// Tells which place on the map a point is. Points are in the reader's own space or the screen's, not in a named one.
@MainActor public struct MapProxy {
    let place: MapPlace

    public func convert(_ point: CGPoint, from space: some CoordinateSpaceProtocol) -> CLLocationCoordinate2D? {
        guard let area = place.area, let origin = place.origin(space.coordinateSpace) else { return nil }
        let point = CGPoint(x: point.x + origin.x, y: point.y + origin.y), shown = place.shown(area)
        guard place.map.contains(point) else { return nil }
        return MKMapPoint(x: area.minX + (point.x - shown.minX) / shown.width * area.width,
                          y: area.minY + (point.y - shown.minY) / shown.height * area.height).coordinate
    }
    public func convert(_ coordinate: CLLocationCoordinate2D, to space: some CoordinateSpaceProtocol) -> CGPoint? {
        guard let area = place.area, let origin = place.origin(space.coordinateSpace),
              let part = MapDrawing.fraction(coordinate, of: area) else { return nil }
        let shown = place.shown(area)
        return CGPoint(x: shown.minX + part.x * shown.width - origin.x, y: shown.minY + part.y * shown.height - origin.y)
    }
}

public struct MapReader<Content: View>: View {
    private let content: (MapProxy) -> Content
    @State private var place = MapPlace()
    public init(@ViewBuilder content: @escaping (MapProxy) -> Content) { self.content = content }

    public var body: some View {
        content(MapProxy(place: place))
            .environment(\.readMap) { [place] area, map in
                place.area = area
                let watched = map.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { place.map = $0 }
                return Group { watched }
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { [place] in place.reader = $0 }
    }
}

/// Set by a reader, so that maps without one don't look for their place.
private struct ReadMap: EnvironmentKey { static let defaultValue: (@MainActor (MKMapRect, Group) -> Group)? = nil }
extension EnvironmentValues {
    var readMap: (@MainActor (MKMapRect, Group) -> Group)? {
        get { self[ReadMap.self] }
        set { self[ReadMap.self] = newValue }
    }
}
