@_spi(Resources) import SwiftUI

public struct MapInteractionModes: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let pan = Self(rawValue: 1), zoom = Self(rawValue: 2), pitch = Self(rawValue: 4), rotate = Self(rawValue: 8)
    public static let all: Self = [.pan, .zoom, .pitch, .rotate]
}

public struct MapCamera: Sendable {
    public var centerCoordinate: CLLocationCoordinate2D
    public var distance, heading, pitch: Double
    public init(centerCoordinate: CLLocationCoordinate2D, distance: Double, heading: Double = 0, pitch: Double = 0) {
        (self.centerCoordinate, self.distance, self.heading, self.pitch) = (centerCoordinate, distance, heading, pitch)
    }
}

public struct MapCameraPosition: Sendable {
    public private(set) var region: MKCoordinateRegion?
    public private(set) var camera: MapCamera?
    public private(set) var rect: MKMapRect?
    public private(set) var followsUserLocation = false
    public var positionedByUser: Bool { false }

    public static let automatic = Self()
    public static func region(_ region: MKCoordinateRegion) -> Self { Self(region: region) }
    public static func camera(_ camera: MapCamera) -> Self { Self(camera: camera) }
    public static func rect(_ rect: MKMapRect) -> Self { Self(rect: rect) }
    public static func item(_ item: MKMapItem, allowsAutomaticPitch: Bool = true) -> Self {
        Self(region: MKCoordinateRegion(center: item.placemark.coordinate, latitudinalMeters: 1000, longitudinalMeters: 1000))
    }
    public static func userLocation(followsHeading: Bool = false, fallback: Self) -> Self {
        var position = fallback
        position.followsUserLocation = true
        return position
    }
    var center: CLLocationCoordinate2D? { region?.center ?? camera?.centerCoordinate ?? rect.map { MKCoordinateRegion($0).center } }
}

public enum MapUserTrackingMode: Sendable { case none, follow }

/// Names the map and where it is, and lists what the app put on it. There are no map tiles.
public struct Map: View {
    private let center: CLLocationCoordinate2D?
    private let items: [AnyMapItem]

    private init(center: CLLocationCoordinate2D?, _ items: [AnyMapItem]) { (self.center, self.items) = (center, items) }

    public init(initialPosition: MapCameraPosition = .automatic, bounds: MapCameraBounds? = nil, interactionModes: MapInteractionModes = .all) {
        self.init(center: initialPosition.center, [])
    }
    public init(initialPosition: MapCameraPosition = .automatic, bounds: MapCameraBounds? = nil, interactionModes: MapInteractionModes = .all,
                @MapContentBuilder content: () -> some MapContent) {
        self.init(center: initialPosition.center, content()._listed)
    }
    public init(position: Binding<MapCameraPosition>, bounds: MapCameraBounds? = nil, interactionModes: MapInteractionModes = .all) {
        self.init(center: position.wrappedValue.center, [])
    }
    public init(position: Binding<MapCameraPosition>, bounds: MapCameraBounds? = nil, interactionModes: MapInteractionModes = .all,
                @MapContentBuilder content: () -> some MapContent) {
        self.init(center: position.wrappedValue.center, content()._listed)
    }
    public init<Selection: Hashable>(
        position: Binding<MapCameraPosition>, bounds: MapCameraBounds? = nil, interactionModes: MapInteractionModes = .all,
        selection: Binding<Selection?>, @MapContentBuilder content: () -> some MapContent
    ) { self.init(center: position.wrappedValue.center, content()._listed) }

    public init(coordinateRegion: Binding<MKCoordinateRegion>, interactionModes: MapInteractionModes = .all, showsUserLocation: Bool = false,
                userTrackingMode: Binding<MapUserTrackingMode>? = nil) {
        self.init(center: coordinateRegion.wrappedValue.center, [])
    }
    public init<Items: RandomAccessCollection>(
        coordinateRegion: Binding<MKCoordinateRegion>, interactionModes: MapInteractionModes = .all, showsUserLocation: Bool = false,
        userTrackingMode: Binding<MapUserTrackingMode>? = nil, annotationItems: Items, annotationContent: (Items.Element) -> some MapAnnotationProtocol
    ) where Items.Element: Identifiable {
        self.init(center: coordinateRegion.wrappedValue.center, annotationItems.map { annotationContent($0)._item })
    }

    private var place: CLLocationCoordinate2D? {
        if let center { return center }
        let places = items.compactMap(\.place)
        guard let rect = places.map({ MKMapRect(origin: MKMapPoint($0), size: MKMapSize()) }).reduce(nil, { $0?.union($1) ?? $1 }) else { return nil }
        return MKMapPoint(x: rect.midX, y: rect.midY).coordinate
    }

    public var body: some View {
        let shown = items.compactMap(\.view)
        ZStack {
            Color(.secondarySystemBackground)
            VStack(spacing: 6) {
                Text(verbatim: "Map").font(.headline).foregroundColor(Color(.label))
                if let place { Text(verbatim: _spelled(place)).font(.footnote).foregroundColor(Color(.secondaryLabel)) }
                SwiftUI.ForEach(shown.indices, id: \.self) { shown[$0] }
            }.padding(12)
        }
        .onAppear { SideEffects.reached("Map", "a placeholder lists what is on the map, without the map") }
    }
}

func _spelled(_ place: CLLocationCoordinate2D) -> String { String(format: "%.4f, %.4f", place.latitude, place.longitude) }

public struct MapCameraBounds: Sendable {
    public init(minimumDistance: Double? = nil, maximumDistance: Double? = nil) {}
    public init(centerCoordinateBounds: MKCoordinateRegion, minimumDistance: Double? = nil, maximumDistance: Double? = nil) {}
}

@MainActor @preconcurrency public protocol MapAnnotationProtocol { var _item: AnyMapItem { get } }
public struct MapMarker: MapAnnotationProtocol {
    public let _item: AnyMapItem
    public init(coordinate: CLLocationCoordinate2D, tint: Color? = nil) {
        _item = AnyMapItem(view: Group(any: Image(systemName: "mappin.circle.fill").foregroundColor(tint ?? .red)), place: coordinate)
    }
}
public struct MapPin: MapAnnotationProtocol {
    public let _item: AnyMapItem
    public init(coordinate: CLLocationCoordinate2D, tint: Color? = nil) {
        _item = AnyMapItem(view: Group(any: Image(systemName: "mappin").foregroundColor(tint ?? .red)), place: coordinate)
    }
}
public struct MapAnnotation: MapAnnotationProtocol {
    public let _item: AnyMapItem
    public init(coordinate: CLLocationCoordinate2D, anchorPoint: CGPoint = CGPoint(x: 0.5, y: 0.5), @ViewBuilder content: () -> some View) {
        _item = AnyMapItem(view: Group(any: content()), place: coordinate)
    }
}

public struct MapStyle: Sendable {
    public enum Elevation: Sendable { case automatic, flat, realistic }
    public enum StandardEmphasis: Sendable { case automatic, muted }
    public static let standard = Self(), hybrid = Self(), imagery = Self()
    public static func standard(elevation: Elevation = .automatic, emphasis: StandardEmphasis = .automatic,
                                pointsOfInterest: PointOfInterestCategories = .all, showsTraffic: Bool = false) -> Self { Self() }
    public static func hybrid(elevation: Elevation = .automatic, pointsOfInterest: PointOfInterestCategories = .all, showsTraffic: Bool = false) -> Self { Self() }
    public static func imagery(elevation: Elevation = .automatic) -> Self { Self() }
}
public struct PointOfInterestCategories: Sendable { public static let all = Self(), excludingAll = Self() }

public struct MapCameraUpdateFrequency: Sendable { public static let continuous = Self(), onEnd = Self() }
public struct MapCameraUpdateContext: Sendable {
    public let camera: MapCamera
    public let region: MKCoordinateRegion
    public let rect: MKMapRect
}

/// Nothing here knows which place on the map a point on the screen is.
public struct MapProxy {
    public func convert(_ point: CGPoint, from space: some Any) -> CLLocationCoordinate2D? { nil }
    public func convert(_ coordinate: CLLocationCoordinate2D, to space: some Any) -> CGPoint? { nil }
}
public struct MapReader<Content: View>: View {
    private let content: (MapProxy) -> Content
    public init(@ViewBuilder content: @escaping (MapProxy) -> Content) { self.content = content }
    public var body: some View { content(MapProxy()) }
}

/// The placeholder has no controls.
public struct MapCompass: View { public init() {}; public var body: some View { EmptyView() } }
public struct MapScaleView: View { public init() {}; public var body: some View { EmptyView() } }
public struct MapPitchToggle: View { public init() {}; public var body: some View { EmptyView() } }
public struct MapUserLocationButton: View { public init() {}; public var body: some View { EmptyView() } }

extension View {
    public func mapStyle(_ style: MapStyle) -> some View { self }
    public func mapControls(@ViewBuilder _ content: () -> some View) -> some View { self }
    public func mapControlVisibility(_ visibility: Visibility) -> some View { self }
    /// The placeholder's camera never moves.
    public func onMapCameraChange(frequency: MapCameraUpdateFrequency = .onEnd, _ action: @escaping () -> Void) -> some View { self }
    public func onMapCameraChange(frequency: MapCameraUpdateFrequency = .onEnd, _ action: @escaping (MapCameraUpdateContext) -> Void) -> some View { self }
}
