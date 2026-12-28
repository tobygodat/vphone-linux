import CoreLocation
import Foundation
@_spi(Resources) import SwiftUI
@_spi(Resources) import UIKit

/// Methods a map view calls on its delegate; each has a do-nothing default.
@MainActor
public protocol MKMapViewDelegate: AnyObject {
    func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool)
    func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool)
    func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView?
    func mapView(_ mapView: MKMapView, annotationView view: MKAnnotationView, didChange newState: MKAnnotationView.DragState, fromOldState oldState: MKAnnotationView.DragState)
    func mapView(_ mapView: MKMapView, didUpdate userLocation: MKUserLocation)
    func mapViewDidFinishLoadingMap(_ mapView: MKMapView)
    func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView)
    func mapView(_ mapView: MKMapView, didDeselect view: MKAnnotationView)
    func mapViewDidChangeVisibleRegion(_ mapView: MKMapView)
    func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer
    func mapView(_ mapView: MKMapView, didChange mode: MKUserTrackingMode, animated: Bool)
}

extension MKMapViewDelegate {
    public func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {}
    public func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {}
    public func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? { nil }
    public func mapView(_ mapView: MKMapView, annotationView view: MKAnnotationView, didChange newState: MKAnnotationView.DragState, fromOldState oldState: MKAnnotationView.DragState) {}
    public func mapView(_ mapView: MKMapView, didUpdate userLocation: MKUserLocation) {}
    public func mapViewDidFinishLoadingMap(_ mapView: MKMapView) {}
    public func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {}
    public func mapView(_ mapView: MKMapView, didDeselect view: MKAnnotationView) {}
    public func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {}
    public func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
        MKOverlayRenderer(overlay: overlay)
    }
    public func mapView(_ mapView: MKMapView, didChange mode: MKUserTrackingMode, animated: Bool) {}
}

/// An embeddable map interface, similar to the one that the Maps app provides.
@preconcurrency @MainActor
open class MKMapView: UIView {
    public required init?(coder: NSCoder) { return nil }

    open weak var delegate: MKMapViewDelegate?
    open var mapType: MKMapType = .standard
    open var showsUserLocation = false
    open var showsCompass = true
    open var showsScale = false
    open var showsTraffic = false
    open var showsBuildings = true
    open var isZoomEnabled = true
    open var isScrollEnabled = true
    open var isRotateEnabled = true
    open var isPitchEnabled = true
    open private(set) var annotations: [MKAnnotation] = [] { didSet { changed() } }
    private var views: [ObjectIdentifier: MKAnnotationView] = [:]
    private var classes: [String: MKAnnotationView.Type] = [:]
    /// The annotation for the device's location, which the map shows when `showsUserLocation` is on.
    public let userLocation = MKUserLocation()
    open var isUserLocationVisible: Bool { showsUserLocation && userLocation.location != nil }
    /// The part of the view annotations are drawn in: the whole view.
    open var annotationVisibleRect: CGRect { bounds }
    /// The overlays on the map, lowest first.
    open private(set) var overlays: [any MKOverlay] = []
    private var overlayLevels: [ObjectIdentifier: MKOverlayLevel] = [:]
    private var overlayRenderers: [ObjectIdentifier: MKOverlayRenderer] = [:]
    /// How the map follows the user's location; setting it tells the delegate.
    open var userTrackingMode: MKUserTrackingMode = .none {
        didSet { delegate?.mapView(self, didChange: userTrackingMode, animated: false) }
    }
    open var selectedAnnotations: [MKAnnotation] = []

    /// The area the map shows; the delegate hears of a change after the call that made it.
    open var region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 37.33, longitude: -122.03),
                                         span: MKCoordinateSpan(latitudeDelta: 0.2, longitudeDelta: 0.2)) {
        didSet {
            guard region != oldValue else { return }
            changed()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                delegate?.mapView(self, regionDidChangeAnimated: false)
                delegate?.mapViewDidChangeVisibleRegion(self)
            }
        }
    }
    open var centerCoordinate: CLLocationCoordinate2D {
        get { region.center }
        set { region.center = newValue }
    }

    /// How the map should be drawn (iOS 16). The drawing stays the same.
    open var preferredConfiguration: MKMapConfiguration = MKStandardMapConfiguration()
    /// The points of interest the map shows.
    open var pointOfInterestFilter: MKPointOfInterestFilter?
    private var cameraPitch: CGFloat = 0
    private var cameraHeading: CLLocationDirection = 0

    /// The camera the map is seen through: its centre and distance follow the region, and setting
    /// it moves the region there (the distance spans the map's height).
    open var camera: MKMapCamera {
        get {
            let camera = MKMapCamera(_region: region)
            camera.pitch = cameraPitch
            camera.heading = cameraHeading
            return camera
        }
        set {
            cameraPitch = newValue.pitch
            cameraHeading = newValue.heading
            let distance = newValue.centerCoordinateDistance
            let aspect = bounds.height > 0 ? Double(bounds.width / bounds.height) : 1
            region = MKCoordinateRegion(center: newValue.centerCoordinate, latitudinalMeters: distance,
                                        longitudinalMeters: distance * aspect)
        }
    }

    open func setCamera(_ camera: MKMapCamera, animated: Bool) { self.camera = camera }

    public override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(red: 242 / 255, green: 239 / 255, blue: 233 / 255, alpha: 1)
    }

    open func setRegion(_ region: MKCoordinateRegion, animated: Bool) { self.region = region }
    open func setCenter(_ coordinate: CLLocationCoordinate2D, animated: Bool) { centerCoordinate = coordinate }
    open func regionThatFits(_ region: MKCoordinateRegion) -> MKCoordinateRegion { region }

    /// The part of the projection behind the whole view, which shows all of the region.
    private var visible: MKMapRect {
        let area = MapDrawing.area(region), size = bounds.size
        guard size.width > 0, size.height > 0 else { return area }
        let scale = max(area.width / Double(size.width), area.height / Double(size.height))
        let width = Double(size.width) * scale, height = Double(size.height) * scale
        return MKMapRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height)
    }
    open var visibleMapRect: MKMapRect {
        get { visible }
        set { region = MKCoordinateRegion(newValue) }
    }
    open func setVisibleMapRect(_ mapRect: MKMapRect, animated: Bool) { visibleMapRect = mapRect }
    open func setVisibleMapRect(_ mapRect: MKMapRect, edgePadding insets: UIEdgeInsets, animated: Bool) { visibleMapRect = mapRect }

    /// The point counts as one in the map itself, whatever view the app names.
    open func convert(_ point: CGPoint, toCoordinateFrom view: UIView?) -> CLLocationCoordinate2D {
        let area = visible, size = bounds.size
        return MKMapPoint(x: area.minX + area.width * (size.width > 0 ? Double(point.x / size.width) : 0.5),
                          y: area.minY + area.height * (size.height > 0 ? Double(point.y / size.height) : 0.5)).coordinate
    }
    open func convert(_ coordinate: CLLocationCoordinate2D, toPointTo view: UIView?) -> CGPoint {
        let area = visible, point = MKMapPoint(coordinate)
        return CGPoint(x: (point.x - area.minX) / area.width * Double(bounds.width), y: (point.y - area.minY) / area.height * Double(bounds.height))
    }

    open func convert(_ rect: CGRect, toRegionFrom view: UIView?) -> MKCoordinateRegion {
        let topLeft = convert(CGPoint(x: rect.minX, y: rect.minY), toCoordinateFrom: view)
        let bottomRight = convert(CGPoint(x: rect.maxX, y: rect.maxY), toCoordinateFrom: view)
        return MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: (topLeft.latitude + bottomRight.latitude) / 2,
                                           longitude: (topLeft.longitude + bottomRight.longitude) / 2),
            span: MKCoordinateSpan(latitudeDelta: abs(topLeft.latitude - bottomRight.latitude),
                                   longitudeDelta: abs(bottomRight.longitude - topLeft.longitude)))
    }

    open func convert(_ region: MKCoordinateRegion, toRectTo view: UIView?) -> CGRect {
        let half = (region.span.latitudeDelta / 2, region.span.longitudeDelta / 2)
        let topLeft = convert(CLLocationCoordinate2D(latitude: region.center.latitude + half.0, longitude: region.center.longitude - half.1), toPointTo: view)
        let bottomRight = convert(CLLocationCoordinate2D(latitude: region.center.latitude - half.0, longitude: region.center.longitude + half.1), toPointTo: view)
        return CGRect(x: min(topLeft.x, bottomRight.x), y: min(topLeft.y, bottomRight.y),
                      width: abs(bottomRight.x - topLeft.x), height: abs(bottomRight.y - topLeft.y))
    }

    open func setUserTrackingMode(_ mode: MKUserTrackingMode, animated: Bool) { userTrackingMode = mode }

    open func addOverlay(_ overlay: any MKOverlay) { addOverlay(overlay, level: .aboveLabels) }
    open func addOverlay(_ overlay: any MKOverlay, level: MKOverlayLevel) {
        SideEffects.reached("MKMapView.addOverlay", "the map is drawn without it")
        overlays.append(overlay)
        overlayLevels[ObjectIdentifier(overlay)] = level
    }
    open func addOverlays(_ overlays: [any MKOverlay]) { for overlay in overlays { addOverlay(overlay) } }
    open func addOverlays(_ overlays: [any MKOverlay], level: MKOverlayLevel) {
        for overlay in overlays { addOverlay(overlay, level: level) }
    }
    open func insertOverlay(_ overlay: any MKOverlay, at index: Int) {
        overlays.insert(overlay, at: min(max(index, 0), overlays.count))
        overlayLevels[ObjectIdentifier(overlay)] = .aboveLabels
    }
    open func removeOverlay(_ overlay: any MKOverlay) {
        overlays.removeAll { $0 === overlay }
        overlayLevels[ObjectIdentifier(overlay)] = nil
        overlayRenderers[ObjectIdentifier(overlay)] = nil
    }
    open func removeOverlays(_ overlays: [any MKOverlay]) { for overlay in overlays { removeOverlay(overlay) } }
    open func overlays(in level: MKOverlayLevel) -> [any MKOverlay] {
        overlays.filter { overlayLevels[ObjectIdentifier($0)] == level }
    }
    /// The renderer the delegate made for an overlay on the map, asked for once.
    open func renderer(for overlay: any MKOverlay) -> MKOverlayRenderer? {
        guard overlays.contains(where: { $0 === overlay }) else { return nil }
        let key = ObjectIdentifier(overlay)
        if let renderer = overlayRenderers[key] { return renderer }
        let renderer = delegate?.mapView(self, rendererFor: overlay) ?? MKOverlayRenderer(overlay: overlay)
        overlayRenderers[key] = renderer
        return renderer
    }

    open func addAnnotation(_ annotation: MKAnnotation) { annotations.append(annotation) }
    open func addAnnotations(_ annotations: [MKAnnotation]) { self.annotations += annotations }
    open func removeAnnotation(_ annotation: MKAnnotation) { annotations.removeAll { $0 === annotation }; views[ObjectIdentifier(annotation)] = nil }
    open func removeAnnotations(_ annotations: [MKAnnotation]) {
        for annotation in annotations { removeAnnotation(annotation) }
    }
    open func selectAnnotation(_ annotation: MKAnnotation, animated: Bool) {
        selectedAnnotations = [annotation]
        guard let view = view(for: annotation) else { return }
        view.setSelected(true, animated: animated)
        delegate?.mapView(self, didSelect: view)
    }
    open func deselectAnnotation(_ annotation: MKAnnotation?, animated: Bool) {
        guard let annotation, selectedAnnotations.contains(where: { $0 === annotation }) else { return }
        selectedAnnotations.removeAll { $0 === annotation }
        guard let view = view(for: annotation) else { return }
        view.setSelected(false, animated: animated)
        delegate?.mapView(self, didDeselect: view)
    }
    /// The annotations whose coordinates lie in `mapRect`, each as the object the app added.
    open func annotations(in mapRect: MKMapRect) -> Set<AnyHashable> {
        var found = Set<AnyHashable>()
        for annotation in annotations where mapRect.contains(MKMapPoint(annotation.coordinate)) {
            if let object = annotation as? NSObject { found.insert(AnyHashable(object)) }
        }
        return found
    }
    open func showAnnotations(_ annotations: [MKAnnotation], animated: Bool) {
        guard let first = annotations.first else { return }
        var minLat = first.coordinate.latitude, maxLat = minLat
        var minLon = first.coordinate.longitude, maxLon = minLon
        for annotation in annotations.dropFirst() {
            minLat = min(minLat, annotation.coordinate.latitude); maxLat = max(maxLat, annotation.coordinate.latitude)
            minLon = min(minLon, annotation.coordinate.longitude); maxLon = max(maxLon, annotation.coordinate.longitude)
        }
        region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2),
                                    span: MKCoordinateSpan(latitudeDelta: max(0.01, (maxLat - minLat) * 1.2), longitudeDelta: max(0.01, (maxLon - minLon) * 1.2)))
    }

    open func register(_ viewClass: AnyClass?, forAnnotationViewWithReuseIdentifier identifier: String) {
        classes[identifier] = viewClass as? MKAnnotationView.Type
    }
    /// Views are never reused.
    open func dequeueReusableAnnotationView(withIdentifier identifier: String) -> MKAnnotationView? { nil }
    open func dequeueReusableAnnotationView(withIdentifier identifier: String, for annotation: MKAnnotation) -> MKAnnotationView {
        (classes[identifier] ?? MKMarkerAnnotationView.self).init(annotation: annotation, reuseIdentifier: identifier)
    }
    open func view(for annotation: MKAnnotation) -> MKAnnotationView? { views[ObjectIdentifier(annotation)] }

    private func shown(_ annotation: MKAnnotation) -> MKAnnotationView {
        if let view = view(for: annotation) { return view }
        let view = delegate?.mapView(self, viewFor: annotation) ?? MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: nil)
        view.prepareForDisplay()
        views[ObjectIdentifier(annotation)] = view
        return view
    }

    @_spi(Resources) open override var content: Group? {
        SideEffects.reached("MKMapView", "a plain ground with the app's annotations, without a map")
        let items = annotations.map { annotation in
            let view = shown(annotation), marker = view as? MKMarkerAnnotationView
            let drawn = marker.map { Group(any: Balloon(color: $0.markerTintColor.map { Color($0) } ?? .red, glyph: $0.glyphText.map { Group(any: Text(verbatim: $0)) })) }
                ?? Group(any: view.hosted.frame(width: Double(view.frame.width), height: Double(view.frame.height))
                    .offset(x: Double(view.centerOffset.x), y: Double(view.centerOffset.y)))
            return _MapItem(place: .point(annotation.coordinate, marker == nil ? .center : .bottom), view: drawn,
                            title: marker == nil ? nil : annotation.title, tag: AnyHashable(ObjectIdentifier(annotation)))
        }
        return Group(any: MapDrawing(region: region, items: items) { [weak self] tag in
            guard let self, let annotation = annotations.first(where: { AnyHashable(ObjectIdentifier($0)) == tag }) else { return }
            selectAnnotation(annotation, animated: true)
        })
    }
}
