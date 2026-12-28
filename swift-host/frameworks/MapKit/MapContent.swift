@_spi(Resources) import SwiftUI
import UIKit

/// What a map shows at its places, such as markers.
@preconcurrency @MainActor public protocol MapContent {
    associatedtype Body: MapContent
    @MapContentBuilder var body: Body { get }
    var _items: [_MapItem] { get }
}

extension MapContent {
    public var _items: [_MapItem] { body._items }

    /// The value that the map's selection gets when a check taps this.
    public func tag(_ tag: some Hashable) -> some MapContent { changed { $0.tag = $0.tag ?? AnyHashable(tag) } }
    public func annotationTitles(_ visibility: Visibility) -> some MapContent { changed { if visibility == .hidden { $0.title = nil } } }
    public func annotationSubtitles(_ visibility: Visibility) -> some MapContent { self }
    public func mapOverlayLevel(level: MKOverlayLevel) -> some MapContent { self }

    private func changed(_ change: (inout _MapItem) -> Void) -> _MapItems {
        _MapItems(_items: _items.map { item in
            var item = item
            change(&item)
            return item
        })
    }
}

extension MapContent where Body == Never { public var body: Never { fatalError() } }
extension Never: MapContent { public typealias Body = Never; public var _items: [_MapItem] { [] } }

public struct _MapItem {
    enum Place {
        /// Where the anchor of the view goes.
        case point(CLLocationCoordinate2D, UnitPoint)
        case circle(CLLocationCoordinate2D, meters: Double)
    }
    let place: Place
    let view: Group
    var title: String?
    var tag: AnyHashable?
}

public struct _MapItems: MapContent {
    public typealias Body = Never
    public let _items: [_MapItem]
}
public typealias EmptyMapContent = _MapItems
extension _MapItems { public init() { _items = [] } }

@preconcurrency @MainActor @resultBuilder public enum MapContentBuilder {
    public static func buildExpression(_ content: some MapContent) -> _MapItems { _MapItems(_items: content._items) }
    public static func buildExpression(_ rows: ForEach) -> _MapItems {
        _MapItems(_items: rows.rows.flatMap { id, _ in (id.base as? MapRow)?.items._items ?? [] })
    }
    public static func buildBlock(_ parts: _MapItems...) -> _MapItems { buildArray(parts) }
    public static func buildArray(_ parts: [_MapItems]) -> _MapItems { _MapItems(_items: parts.flatMap(\._items)) }
    public static func buildOptional(_ part: _MapItems?) -> _MapItems { part ?? _MapItems() }
    public static func buildEither(first: _MapItems) -> _MapItems { first }
    public static func buildEither(second: _MapItems) -> _MapItems { second }
    public static func buildLimitedAvailability(_ part: _MapItems) -> _MapItems { part }
}

/// Carries what one row of a `ForEach` puts on the map.
private struct MapRow: Hashable {
    let id: AnyHashable
    let items: _MapItems
    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

extension ForEach {
    public init<Data: RandomAccessCollection, ID: Hashable>(
        _ data: Data, id: KeyPath<Data.Element, ID>, @MapContentBuilder content: (Data.Element) -> _MapItems
    ) {
        self.init(data.map { MapRow(id: AnyHashable($0[keyPath: id]), items: content($0)) }, id: \.self) { _ in EmptyView() }
    }
    public init<Data: RandomAccessCollection>(_ data: Data, @MapContentBuilder content: (Data.Element) -> _MapItems) where Data.Element: Identifiable {
        self.init(data, id: \.id, content: content)
    }
}

/// A balloon with its tip on the coordinate, and its title below.
public struct Marker: MapContent {
    public typealias Body = Never
    private let coordinate: CLLocationCoordinate2D
    private let title: String?
    private let glyph: Group?
    private var color = Color.red

    private init(_ title: String?, _ glyph: Group?, _ coordinate: CLLocationCoordinate2D) {
        (self.title, self.glyph, self.coordinate) = (title, glyph, coordinate)
    }
    @_disfavoredOverload public init(_ title: some StringProtocol, coordinate: CLLocationCoordinate2D) { self.init(String(title), nil, coordinate) }
    @_disfavoredOverload public init(_ title: some StringProtocol, systemImage: String, coordinate: CLLocationCoordinate2D) {
        self.init(String(title), Group(any: Image(systemName: systemImage)), coordinate)
    }
    @_disfavoredOverload public init(_ title: some StringProtocol, monogram: Text, coordinate: CLLocationCoordinate2D) {
        self.init(String(title), Group(any: monogram), coordinate)
    }
    public init(_ title: Text, coordinate: CLLocationCoordinate2D) { self.init(title.plain, nil, coordinate) }
    public init(coordinate: CLLocationCoordinate2D, @ViewBuilder label: () -> Group) { self.init(nil, label(), coordinate) }
    public init(item: MKMapItem) { self.init(item.name, nil, item.coordinate) }

    public func tint(_ color: Color?) -> Marker {
        var copy = self
        copy.color = color ?? .red
        return copy
    }

    public var _items: [_MapItem] { [_MapItem(place: .point(coordinate, .bottom), view: Group(any: Balloon(color: color, glyph: glyph)), title: title)] }
}

struct Balloon: View {
    var color = Color.red
    var glyph: Group?

    var body: some View {
        ZStack {
            Circle().fill(color).frame(width: 28, height: 28)
            if let glyph {
                glyph.font(.system(size: 13, weight: .semibold)).foregroundColor(.white).lineLimit(1).frame(width: 24, height: 24)
            } else {
                Circle().fill(Color.white).frame(width: 9, height: 9)
            }
        }
    }
}

/// The app's own view at a coordinate, with its title below.
public struct Annotation: MapContent {
    public typealias Body = Never
    public let _items: [_MapItem]

    @_disfavoredOverload public init(
        _ title: some StringProtocol, coordinate: CLLocationCoordinate2D, anchor: UnitPoint = .center, @ViewBuilder content: () -> Group
    ) {
        _items = [_MapItem(place: .point(coordinate, anchor), view: content(), title: String(title))]
    }
    public init(_ title: Text, coordinate: CLLocationCoordinate2D, anchor: UnitPoint = .center, @ViewBuilder content: () -> Group) {
        self.init(title.plain, coordinate: coordinate, anchor: anchor, content: content)
    }
    public init(
        coordinate: CLLocationCoordinate2D, anchor: UnitPoint = .center, @ViewBuilder content: () -> Group, @ViewBuilder label: () -> Group
    ) {
        let view = Group(any: VStack(spacing: 2) { content(); label().font(.system(size: 11, weight: .medium)) })
        _items = [_MapItem(place: .point(coordinate, anchor), view: view)]
    }
}

/// A circle whose radius is in metres on the ground.
public struct MapCircle: MapContent {
    public typealias Body = Never
    private let center: CLLocationCoordinate2D
    private let radius: Double
    private var fill = Group(any: Circle().fill(Color.blue.opacity(0.2)))
    private var line: Group?

    public init(center: CLLocationCoordinate2D, radius: CLLocationDistance) { (self.center, self.radius) = (center, radius) }
    public init(_ circle: MKCircle) { self.init(center: circle.coordinate, radius: circle.radius) }

    public func foregroundStyle(_ style: some ShapeStyle) -> MapCircle {
        var copy = self
        copy.fill = Group(any: Circle().fill(style))
        return copy
    }
    public func stroke(_ style: some ShapeStyle, lineWidth: Double = 1) -> MapCircle {
        var copy = self
        copy.line = Group(any: Circle().stroke(style, lineWidth: lineWidth))
        return copy
    }
    public func stroke(_ style: some ShapeStyle, style stroke: StrokeStyle) -> MapCircle {
        var copy = self
        copy.line = Group(any: Circle().stroke(style, style: stroke))
        return copy
    }

    public var _items: [_MapItem] {
        [_MapItem(place: .circle(center, meters: radius), view: Group(any: ZStack { fill; if let line { line } }))]
    }
}

/// Lines and areas. The host leaves them out of the drawing.
public protocol _MapPath: MapContent where Body == Never {}
extension _MapPath {
    public var _items: [_MapItem] {
        SideEffects.reached("\(Self.self)", "the map is drawn without it")
        return []
    }
    public func foregroundStyle(_ style: some ShapeStyle) -> Self { self }
    public func stroke(_ style: some ShapeStyle, lineWidth: Double = 1) -> Self { self }
    public func stroke(_ style: some ShapeStyle, style stroke: StrokeStyle) -> Self { self }
    public func stroke(lineWidth: Double = 1) -> Self { self }
}
public struct MapPolyline: _MapPath {
    public enum ContourStyle: Sendable { case straight, geodesic }
    public init(coordinates: [CLLocationCoordinate2D], contourStyle: ContourStyle = .straight) {}
    public init(points: [MKMapPoint], contourStyle: ContourStyle = .straight) {}
    public init(_ line: MKPolyline) {}
}
public struct MapPolygon: _MapPath {
    public init(coordinates: [CLLocationCoordinate2D]) {}
    public init(points: [MKMapPoint]) {}
    public init(_ polygon: MKPolygon) {}
}

/// There is no location, so this shows nothing.
public struct UserAnnotation: MapContent {
    public typealias Body = Never
    public init(anchor: UnitPoint = .center) {}
    public init(anchor: UnitPoint = .center, @ViewBuilder content: () -> Group) {}
    public var _items: [_MapItem] { [] }
}

/// The annotations of `Map(coordinateRegion:annotationItems:)`.
@preconcurrency @MainActor public protocol MapAnnotationProtocol { var _item: _MapItem { get } }

public struct MapPin: MapAnnotationProtocol {
    public let _item: _MapItem
    public init(coordinate: CLLocationCoordinate2D, tint: Color? = nil) { _item = MapMarker(coordinate: coordinate, tint: tint)._item }
}
public struct MapMarker: MapAnnotationProtocol {
    public let _item: _MapItem
    public init(coordinate: CLLocationCoordinate2D, tint: Color? = nil) {
        _item = _MapItem(place: .point(coordinate, .bottom), view: Group(any: Balloon(color: tint ?? .red)))
    }
}
public struct MapAnnotation: MapAnnotationProtocol {
    public let _item: _MapItem
    public init(coordinate: CLLocationCoordinate2D, anchorPoint: CGPoint = CGPoint(x: 0.5, y: 0.5), @ViewBuilder content: () -> Group) {
        _item = _MapItem(place: .point(coordinate, UnitPoint(x: Double(anchorPoint.x), y: Double(anchorPoint.y))), view: content())
    }
}
