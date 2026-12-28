@_spi(Resources) import SwiftUI
import UIKit

/// Shows its content on a plain ground, at the right places for its region.
public struct Map: View {
    private let position: MapCameraPosition
    private let content: _MapItems
    private var select: ((AnyHashable) -> Void)?
    @Environment(\.readMap) private var read

    public init(
        initialPosition: MapCameraPosition = .automatic, bounds: MapCameraBounds? = nil, interactionModes: MapInteractionModes = .all,
        scope: Namespace.ID? = nil, @MapContentBuilder content: () -> _MapItems = { _MapItems() }
    ) {
        (position, self.content) = (initialPosition, content())
    }
    public init(
        position: Binding<MapCameraPosition>, bounds: MapCameraBounds? = nil, interactionModes: MapInteractionModes = .all,
        scope: Namespace.ID? = nil, @MapContentBuilder content: () -> _MapItems = { _MapItems() }
    ) {
        (self.position, self.content) = (position.wrappedValue, content())
    }
    public init<Value: Hashable>(
        initialPosition: MapCameraPosition = .automatic, bounds: MapCameraBounds? = nil, interactionModes: MapInteractionModes = .all,
        selection: Binding<Value?>, scope: Namespace.ID? = nil, @MapContentBuilder content: () -> _MapItems
    ) {
        (position, self.content) = (initialPosition, content())
        select = { selection.wrappedValue = $0.base as? Value }
    }
    public init<Value: Hashable>(
        position: Binding<MapCameraPosition>, bounds: MapCameraBounds? = nil, interactionModes: MapInteractionModes = .all,
        selection: Binding<Value?>, scope: Namespace.ID? = nil, @MapContentBuilder content: () -> _MapItems
    ) {
        (self.position, self.content) = (position.wrappedValue, content())
        select = { selection.wrappedValue = $0.base as? Value }
    }

    public init(
        coordinateRegion: Binding<MKCoordinateRegion>, interactionModes: MapInteractionModes = .all, showsUserLocation: Bool = false,
        userTrackingMode: Binding<MapUserTrackingMode>? = nil
    ) {
        (position, content) = (.region(coordinateRegion.wrappedValue), _MapItems())
    }
    public init<Items: RandomAccessCollection>(
        coordinateRegion: Binding<MKCoordinateRegion>, interactionModes: MapInteractionModes = .all, showsUserLocation: Bool = false,
        userTrackingMode: Binding<MapUserTrackingMode>? = nil, annotationItems: Items,
        annotationContent: (Items.Element) -> some MapAnnotationProtocol
    ) where Items.Element: Identifiable {
        (position, content) = (.region(coordinateRegion.wrappedValue), _MapItems(_items: annotationItems.map { annotationContent($0)._item }))
    }
    public init(mapRect: Binding<MKMapRect>, interactionModes: MapInteractionModes = .all, showsUserLocation: Bool = false,
                userTrackingMode: Binding<MapUserTrackingMode>? = nil) {
        (position, content) = (.rect(mapRect.wrappedValue), _MapItems())
    }

    public var body: some View {
        let _ = SideEffects.reached("Map", "a plain ground with the app's markers, without a map")
        let region = position.shown ?? MapDrawing.region(around: content._items)
        let drawing = MapDrawing(region: region, items: content._items, select: select)
        if let read { read(MapDrawing.area(region), Group { drawing }) } else { drawing }
    }
}

public struct MapInteractionModes: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let pan = Self(rawValue: 1), zoom = Self(rawValue: 2), pitch = Self(rawValue: 4), rotate = Self(rawValue: 8)
    public static let all = Self(rawValue: 15)
}

public enum MapUserTrackingMode: Hashable, Sendable { case none, follow }

public struct MapCameraBounds: Sendable {
    public init(centerCoordinateBounds: MKCoordinateRegion, minimumDistance: Double? = nil, maximumDistance: Double? = nil) {}
    public init(centerCoordinateBounds: MKMapRect, minimumDistance: Double? = nil, maximumDistance: Double? = nil) {}
    public init(minimumDistance: Double? = nil, maximumDistance: Double? = nil) {}
}

public enum MapCameraUpdateFrequency: Sendable { case onEnd, continuous }
public struct MapCameraUpdateContext: Sendable {
    public let camera: MapCamera
    public let region: MKCoordinateRegion
    public let rect: MKMapRect
}

/// Every style draws the same.
public struct MapStyle: Sendable {
    public enum Elevation: Hashable, Sendable { case automatic, flat, realistic }
    public enum StandardEmphasis: Hashable, Sendable { case automatic, muted }
    public static let standard = Self(), imagery = Self(), hybrid = Self()
    public static func standard(
        elevation: Elevation = .automatic, emphasis: StandardEmphasis = .automatic, pointsOfInterest: PointOfInterestCategories = .all, showsTraffic: Bool = false
    ) -> Self { Self() }
    public static func imagery(elevation: Elevation = .automatic) -> Self { Self() }
    public static func hybrid(elevation: Elevation = .automatic, pointsOfInterest: PointOfInterestCategories = .all, showsTraffic: Bool = false) -> Self { Self() }
}

public struct PointOfInterestCategories: Hashable, Sendable {
    private let filter: MKPointOfInterestFilter
    public static let all = Self(filter: .includingAll), excludingAll = Self(filter: .excludingAll)
    public static func including(_ categories: [MKPointOfInterestCategory]) -> Self { Self(filter: MKPointOfInterestFilter(including: categories)) }
    public static func excluding(_ categories: [MKPointOfInterestCategory]) -> Self { Self(filter: MKPointOfInterestFilter(excluding: categories)) }
}

extension View {
    public func mapStyle(_ style: MapStyle) -> some View { self }
    public func mapControls(@ViewBuilder _ content: () -> Group) -> some View { self }
    public func mapControlVisibility(_ visibility: Visibility) -> some View { self }
    public func mapScope(_ scope: Namespace.ID) -> some View { self }
    /// The camera never moves by itself, so the action never runs.
    public func onMapCameraChange(frequency: MapCameraUpdateFrequency = .onEnd, _ action: @escaping (MapCameraUpdateContext) -> Void) -> some View { self }
    public func onMapCameraChange(frequency: MapCameraUpdateFrequency = .onEnd, _ action: @escaping () -> Void) -> some View { self }
}

/// The controls of a map. The drawing leaves them out.
public struct MapCompass: View { public init(scope: Namespace.ID? = nil) {}; public var body: some View { EmptyView() } }
public struct MapScaleView: View { public init(anchorEdge: HorizontalEdge = .leading, scope: Namespace.ID? = nil) {}; public var body: some View { EmptyView() } }
public struct MapUserLocationButton: View { public init(scope: Namespace.ID? = nil) {}; public var body: some View { EmptyView() } }
public struct MapPitchToggle: View { public init(scope: Namespace.ID? = nil) {}; public var body: some View { EmptyView() } }
