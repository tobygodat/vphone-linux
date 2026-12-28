@_spi(Resources) import SwiftUI

/// What a map shows. The placeholder lists it under the map's name, so that checks can read and tap it.
@MainActor @preconcurrency public protocol MapContent {
    associatedtype Body: MapContent
    @MapContentBuilder var body: Body { get }
    var _listed: [AnyMapItem] { get }
}
extension MapContent { public var _listed: [AnyMapItem] { body._listed } }
extension Never: MapContent {
    public var body: Never { fatalError("Never has no content.") }
    public var _listed: [AnyMapItem] { [] }
}

public struct AnyMapItem {
    let view: Group?
    let place: CLLocationCoordinate2D?
}
public protocol _MapItem: MapContent where Body == Never {}
extension _MapItem { public var body: Never { fatalError("The map draws this itself.") } }

@resultBuilder @MainActor public enum MapContentBuilder {
    public static func buildBlock() -> EmptyMapContent { EmptyMapContent() }
    public static func buildExpression<C: MapContent>(_ content: C) -> C { content }
    public static func buildBlock<each C: MapContent>(_ content: repeat each C) -> _MapList {
        var all: [AnyMapItem] = []
        repeat all += (each content)._listed
        return _MapList(_listed: all)
    }
    public static func buildIf<C: MapContent>(_ content: C?) -> _MapList { _MapList(_listed: content?._listed ?? []) }
    public static func buildEither<C: MapContent>(first: C) -> _MapList { _MapList(_listed: first._listed) }
    public static func buildEither<C: MapContent>(second: C) -> _MapList { _MapList(_listed: second._listed) }
    public static func buildLimitedAvailability<C: MapContent>(_ content: C) -> _MapList { _MapList(_listed: content._listed) }
}

public struct _MapList: _MapItem { public let _listed: [AnyMapItem] }
public struct EmptyMapContent: _MapItem {
    public init() {}
    public var _listed: [AnyMapItem] { [] }
}

public struct Marker: _MapItem {
    public let _listed: [AnyMapItem]
    init(_ label: Group, _ place: CLLocationCoordinate2D) { _listed = [AnyMapItem(view: label, place: place)] }
    @_disfavoredOverload public init(_ title: some StringProtocol, coordinate: CLLocationCoordinate2D) {
        self.init(Group(any: Label(String(title), systemImage: "mappin")), coordinate)
    }
    @_disfavoredOverload public init(_ title: some StringProtocol, systemImage: String, coordinate: CLLocationCoordinate2D) {
        self.init(Group(any: Label(String(title), systemImage: systemImage)), coordinate)
    }
    @_disfavoredOverload public init(_ title: some StringProtocol, image: String, coordinate: CLLocationCoordinate2D) {
        self.init(Group(any: Text(verbatim: String(title))), coordinate)
    }
    public init(coordinate: CLLocationCoordinate2D, @ViewBuilder label: () -> some View) { self.init(Group(any: label()), coordinate) }
    public init(item: MKMapItem) { self.init(Group(any: Label(item.name ?? "Unknown Location", systemImage: "mappin")), item.placemark.coordinate) }
}

public struct Annotation: _MapItem {
    public let _listed: [AnyMapItem]
    public init(_ title: some StringProtocol, coordinate: CLLocationCoordinate2D, anchor: UnitPoint = .center, @ViewBuilder content: () -> some View) {
        let (title, content) = (String(title), content())
        _listed = [AnyMapItem(view: Group(any: VStack(spacing: 2) {
            content
            if !title.isEmpty { Text(verbatim: title).font(.caption) }
        }), place: coordinate)]
    }
    public init(coordinate: CLLocationCoordinate2D, anchor: UnitPoint = .center, @ViewBuilder content: () -> some View, @ViewBuilder label: () -> some View) {
        let (content, label) = (content(), label())
        _listed = [AnyMapItem(view: Group(any: VStack(spacing: 2) { content; label.font(.caption) }), place: coordinate)]
    }
}

/// There is no location, so the person is nowhere on the map, as on a phone that refuses the app.
public struct UserAnnotation: _MapItem {
    public init() {}
    public init(anchor: UnitPoint = .center, @ViewBuilder content: () -> some View) {}
    public var _listed: [AnyMapItem] { [] }
}

/// A line or an area. The placeholder has nowhere to draw one.
public struct _MapShape: _MapItem {
    let places: [CLLocationCoordinate2D]
    public var _listed: [AnyMapItem] { places.map { AnyMapItem(view: nil, place: $0) } }
}
@MainActor public func MapPolyline(coordinates: [CLLocationCoordinate2D], contourStyle: _ContourStyle = .straight) -> _MapShape { _MapShape(places: coordinates) }
@MainActor public func MapPolygon(coordinates: [CLLocationCoordinate2D]) -> _MapShape { _MapShape(places: coordinates) }
@MainActor public func MapCircle(center: CLLocationCoordinate2D, radius: CLLocationDistance) -> _MapShape { _MapShape(places: [center]) }
public enum _ContourStyle: Sendable { case straight, geodesic }

extension MapContent {
    public func tint(_ color: Color?) -> some MapContent { self }
    public func tag(_ tag: some Hashable) -> some MapContent { self }
    public func annotationTitles(_ visibility: Visibility) -> some MapContent { self }
    public func annotationSubtitles(_ visibility: Visibility) -> some MapContent { self }
    public func foregroundStyle(_ style: some ShapeStyle) -> some MapContent { self }
    public func stroke(_ style: some ShapeStyle, lineWidth: Double = 1) -> some MapContent { self }
    public func stroke(_ style: some ShapeStyle, style stroke: StrokeStyle) -> some MapContent { self }
}
