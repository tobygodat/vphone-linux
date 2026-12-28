@_spi(Resources) import SwiftUI
import UIKit

/// A plain ground with the items on it. The whole region is in view, with its middle in the middle.
struct MapDrawing: View {
    let region: MKCoordinateRegion
    let items: [_MapItem]
    var select: ((AnyHashable) -> Void)?

    var body: some View {
        let area = Self.area(region)
        ZStack {
            Color(red: 0.95, green: 0.94, blue: 0.91)
            Color.clear.aspectRatio(area.width / area.height, contentMode: .fit).overlay {
                ForEach(items.indices, id: \.self) { index in placed(items[index], in: area) }
            }
        }
        .clipped()
    }

    @ViewBuilder private func placed(_ item: _MapItem, in area: MKMapRect) -> Group {
        switch item.place {
        case .point(let coordinate, let anchor):
            if let point = Self.fraction(coordinate, of: area) { tappable(item).spot(point, anchor: anchor, size: nil) }
        case .circle(let center, let meters):
            if let point = Self.fraction(center, of: area) {
                let size = 2 * meters * MKMapPointsPerMeterAtLatitude(center.latitude)
                if size / min(area.width, area.height) < 100 {
                    item.view.spot(point, anchor: .center, size: (size / area.width, size / area.height))
                }
            }
        }
    }

    @ViewBuilder private func tappable(_ item: _MapItem) -> Group {
        if let select, let tag = item.tag {
            // Checks find it by its title, which is no part of the label because it hangs below.
            if let title = item.title, !title.isEmpty {
                Button { select(tag) } label: { titled(item) }.buttonStyle(.plain).accessibilityLabel(title)
            } else {
                Button { select(tag) } label: { titled(item) }.buttonStyle(.plain)
            }
        } else {
            titled(item)
        }
    }

    /// The title hangs below the view and takes no room, so that the anchor stays on the coordinate.
    @ViewBuilder private func titled(_ item: _MapItem) -> Group {
        if let title = item.title, !title.isEmpty {
            item.view.overlay(alignment: .bottom) {
                Text(verbatim: title).font(.system(size: 11, weight: .medium)).foregroundColor(.black).fixedSize()
                    .frame(width: 0, height: 0, alignment: .top).offset(y: 2)
            }
        } else {
            item.view
        }
    }

    static func area(_ region: MKCoordinateRegion) -> MKMapRect {
        guard CLLocationCoordinate2DIsValid(region.center) else { return .world }
        let height = min(max(region.span.latitudeDelta, 1e-4), 180) / 2, width = min(max(region.span.longitudeDelta, 1e-4), 360)
        let top = MKMapPoint(CLLocationCoordinate2D(latitude: region.center.latitude + height, longitude: region.center.longitude))
        let bottom = MKMapPoint(CLLocationCoordinate2D(latitude: region.center.latitude - height, longitude: region.center.longitude))
        let across = width / 360 * MKMapSize.world.width
        return MKMapRect(x: top.x - across / 2, y: top.y, width: across, height: max(bottom.y - top.y, 1))
    }

    /// Nil for a place that is far outside of the map.
    static func fraction(_ coordinate: CLLocationCoordinate2D, of area: MKMapRect) -> UnitPoint? {
        guard CLLocationCoordinate2DIsValid(coordinate) else { return nil }
        let point = MKMapPoint(coordinate), world = MKMapSize.world.width
        let across = (point.x - area.midX).remainder(dividingBy: world) / area.width + 0.5, down = (point.y - area.minY) / area.height
        return abs(across) < 100 && abs(down) < 100 ? UnitPoint(x: across, y: down) : nil
    }

    /// A region with every item in it, or the world without items.
    static func region(around items: [_MapItem]) -> MKCoordinateRegion {
        let spots = items.compactMap { item -> MKMapRect? in
            switch item.place {
            case .point(let point, _): CLLocationCoordinate2DIsValid(point) ? MKMapRect(origin: MKMapPoint(point), size: MKMapSize()) : nil
            case .circle(let center, let meters): MKCircle(center: center, radius: meters).boundingMapRect
            }
        }
        guard let first = spots.first else { return MKCoordinateRegion(.world) }
        let all = spots.dropFirst().reduce(first) { $0.union($1) }
        let middle = MKMapPoint(x: all.midX, y: all.midY).coordinate
        let least = 2000 * MKMapPointsPerMeterAtLatitude(middle.latitude), width = max(all.width * 1.4, least), height = max(all.height * 1.4, least)
        return MKCoordinateRegion(MKMapRect(x: all.midX - width / 2, y: all.midY - height / 2, width: width, height: height))
    }
}
