@_spi(Resources) import SwiftUI

public enum MKMapType: UInt, Sendable { case standard, satellite, hybrid, satelliteFlyover, hybridFlyover, mutedStandard }

public protocol MKAnnotation: AnyObject {
    var coordinate: CLLocationCoordinate2D { get }
    var title: String? { get }
    var subtitle: String? { get }
}
extension MKAnnotation {
    public var title: String? { nil }
    public var subtitle: String? { nil }
}
public protocol MKOverlay: MKAnnotation { var boundingMapRect: MKMapRect { get } }

open class MKShape: NSObject {
    open var title: String?
    open var subtitle: String?
}
open class MKPointAnnotation: MKShape, MKAnnotation {
    open var coordinate = CLLocationCoordinate2D()
    public override init() {}
    public convenience init(coordinate: CLLocationCoordinate2D, title: String? = nil, subtitle: String? = nil) {
        self.init()
        (self.coordinate, self.title, self.subtitle) = (coordinate, title, subtitle)
    }
}
open class MKMultiPoint: MKShape, MKOverlay {
    public let coordinates: [CLLocationCoordinate2D]
    public var pointCount: Int { coordinates.count }
    public init(coordinates: [CLLocationCoordinate2D], count: Int) { self.coordinates = Array(coordinates.prefix(count)) }
    public var boundingMapRect: MKMapRect { coordinates.reduce(.null) { $0.union(MKMapRect(origin: MKMapPoint($1), size: MKMapSize())) } }
    public var coordinate: CLLocationCoordinate2D { MKMapPoint(x: boundingMapRect.midX, y: boundingMapRect.midY).coordinate }
}
open class MKPolyline: MKMultiPoint {}
open class MKPolygon: MKMultiPoint {}
open class MKCircle: MKShape, MKOverlay {
    public let coordinate: CLLocationCoordinate2D
    public let radius: CLLocationDistance
    public init(center: CLLocationCoordinate2D, radius: CLLocationDistance) { (coordinate, self.radius) = (center, radius) }
    public var boundingMapRect: MKMapRect { MKMapRect(origin: MKMapPoint(coordinate), size: MKMapSize()) }
}

@MainActor open class MKOverlayRenderer: NSObject {
    open var alpha: CGFloat = 1
    public nonisolated override init() {}
}
open class MKOverlayPathRenderer: MKOverlayRenderer {
    open var fillColor: UIColor?
    open var strokeColor: UIColor?
    open var lineWidth: CGFloat = 0
}
open class MKPolylineRenderer: MKOverlayPathRenderer { public init(polyline: MKPolyline) {} }
open class MKPolygonRenderer: MKOverlayPathRenderer { public init(polygon: MKPolygon) {} }
open class MKCircleRenderer: MKOverlayPathRenderer { public init(circle: MKCircle) {} }

open class MKAnnotationView: UIView {
    public enum DragState: UInt, Sendable { case none, starting, dragging, canceling, ending }
    open var annotation: (any MKAnnotation)?
    public let reuseIdentifier: String?
    open var image: UIImage?
    open var canShowCallout = false
    open var isDraggable = false
    open var isEnabled = true
    open var centerOffset = CGPoint.zero
    open var leftCalloutAccessoryView, rightCalloutAccessoryView, detailCalloutAccessoryView: UIView?
    public init(annotation: (any MKAnnotation)?, reuseIdentifier: String?) {
        (self.annotation, self.reuseIdentifier) = (annotation, reuseIdentifier)
        super.init(frame: .zero)
    }
    public required init?(coder: NSCoder) { nil }
}
open class MKPinAnnotationView: MKAnnotationView { open var pinTintColor: UIColor?; open var animatesDrop = false }
open class MKMarkerAnnotationView: MKAnnotationView { open var markerTintColor, glyphTintColor: UIColor?; open var glyphText: String?; open var glyphImage: UIImage? }

@MainActor @preconcurrency public protocol MKMapViewDelegate: AnyObject {
    func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView?
    func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer
    func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool)
    func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView)
    func mapView(_ mapView: MKMapView, annotationView view: MKAnnotationView, didChange newState: MKAnnotationView.DragState, fromOldState oldState: MKAnnotationView.DragState)
}
extension MKMapViewDelegate {
    public func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? { nil }
    public func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer { MKOverlayRenderer() }
    public func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {}
    public func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {}
    public func mapView(_ mapView: MKMapView, annotationView view: MKAnnotationView, didChange newState: MKAnnotationView.DragState, fromOldState oldState: MKAnnotationView.DragState) {}
}

/// Names the map, where it is and the titles on it.
open class MKMapView: _PlaceholderView {
    open weak var delegate: (any MKMapViewDelegate)?
    open var mapType = MKMapType.standard
    open var showsUserLocation = false
    open var showsCompass = true
    open var showsScale = false
    open var isZoomEnabled = true, isScrollEnabled = true, isRotateEnabled = true, isPitchEnabled = true
    open var region = MKCoordinateRegion() { didSet { describe() } }
    open var centerCoordinate: CLLocationCoordinate2D { get { region.center } set { region.center = newValue } }
    open private(set) var annotations: [any MKAnnotation] = [] { didSet { describe() } }
    open private(set) var overlays: [any MKOverlay] = []

    public override init(frame: CGRect) {
        super.init(frame: frame)
        name = "Map"
    }
    public required init?(coder: NSCoder) { nil }

    private func describe() { detail = ([_spelled(region.center)] + annotations.compactMap(\.title)).joined(separator: "\n") }

    open func setRegion(_ region: MKCoordinateRegion, animated: Bool) {
        self.region = region
        delegate?.mapView(self, regionDidChangeAnimated: animated)
    }
    open func setCenter(_ coordinate: CLLocationCoordinate2D, animated: Bool) { setRegion(MKCoordinateRegion(center: coordinate, span: region.span), animated: animated) }
    open func setVisibleMapRect(_ rect: MKMapRect, animated: Bool) { if !rect.isNull { setRegion(MKCoordinateRegion(rect), animated: animated) } }
    open func setVisibleMapRect(_ rect: MKMapRect, edgePadding: UIEdgeInsets, animated: Bool) { setVisibleMapRect(rect, animated: animated) }
    open func addAnnotation(_ annotation: any MKAnnotation) { annotations.append(annotation) }
    open func addAnnotations(_ all: [any MKAnnotation]) { annotations += all }
    open func removeAnnotation(_ annotation: any MKAnnotation) { annotations.removeAll { $0 === annotation } }
    open func removeAnnotations(_ all: [any MKAnnotation]) { annotations.removeAll { old in all.contains { $0 === old } } }
    open func addOverlay(_ overlay: any MKOverlay) { overlays.append(overlay) }
    open func addOverlays(_ all: [any MKOverlay]) { overlays += all }
    open func removeOverlay(_ overlay: any MKOverlay) { overlays.removeAll { $0 === overlay } }
    open func removeOverlays(_ all: [any MKOverlay]) { overlays.removeAll { old in all.contains { $0 === old } } }
    open func dequeueReusableAnnotationView(withIdentifier identifier: String) -> MKAnnotationView? { nil }
    open func register(_ viewClass: AnyClass?, forAnnotationViewWithReuseIdentifier identifier: String) {}
    /// The placeholder draws no places, so every point is the middle of the map.
    open func convert(_ point: CGPoint, toCoordinateFrom view: UIView?) -> CLLocationCoordinate2D { region.center }

    open override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { SideEffects.reached("MKMapView", "a placeholder names the place, without the map") }
    }
}
