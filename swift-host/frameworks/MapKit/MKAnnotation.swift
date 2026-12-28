import CoreLocation
@_spi(Resources) import SwiftUI
@_spi(Resources) import UIKit

/// An object that provides map-related data to a map view.
public protocol MKAnnotation: NSObjectProtocol {
    var coordinate: CLLocationCoordinate2D { get }
    var title: String? { get }
    var subtitle: String? { get }
}

extension MKAnnotation {
    public var title: String? { nil }
    public var subtitle: String? { nil }
}
/// An annotation at a point, with a title and subtitle.
open class MKPointAnnotation: NSObject, MKAnnotation {
    open var coordinate: CLLocationCoordinate2D
    open var title: String?
    open var subtitle: String?
    public override init() {
        coordinate = CLLocationCoordinate2D()
        super.init()
    }
    public init(coordinate: CLLocationCoordinate2D, title: String? = nil, subtitle: String? = nil) {
        self.coordinate = coordinate
        self.title = title
        self.subtitle = subtitle
        super.init()
    }
}

/// The type of map to display.
public enum MKMapType: UInt, Sendable {
    case standard = 0, satellite, hybrid, satelliteFlyover, hybridFlyover, mutedStandard
}

/// The view that presents an annotation on the map.
@preconcurrency @MainActor
open class MKAnnotationView: UIView {
    public required init?(coder: NSCoder) { return nil }
    open var annotation: MKAnnotation?
    open private(set) var reuseIdentifier: String?
    open var image: UIImage? { didSet { changed() } }
    open var canShowCallout = false
    open var isDraggable = false
    open var centerOffset = CGPoint.zero
    open var leftCalloutAccessoryView: UIView?
    open var rightCalloutAccessoryView: UIView?
    open var detailCalloutAccessoryView: UIView?
    open var clusteringIdentifier: String?
    open var calloutOffset = CGPoint.zero
    open var isEnabled = true
    open var isSelected = false
    open var zPriority = MKAnnotationViewZPriority.defaultUnselected
    open var selectedZPriority = MKAnnotationViewZPriority.defaultSelected
    open var displayPriority = MKFeatureDisplayPriority.required
    open var collisionMode = MKAnnotationViewCollisionMode.rectangle
    open var dragState = MKAnnotationView.DragState.none
    public required init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        self.annotation = annotation
        self.reuseIdentifier = reuseIdentifier
        super.init(frame: .zero)
    }
    public override init(frame: CGRect) { super.init(frame: frame) }
    open override var frame: CGRect {
        get { image.map { CGRect(origin: super.frame.origin, size: $0.size) } ?? super.frame }
        set { super.frame = newValue }
    }
    @_spi(Resources) open override var content: Group? { image.map { Group(any: Image(uiImage: $0)) } }

    open func prepareForReuse() {}
    /// Called before the view is shown, after its annotation is set; subclasses set up their look here.
    open func prepareForDisplay() {}
    open func setSelected(_ selected: Bool, animated: Bool) { isSelected = selected }
    open func setDragState(_ newDragState: MKAnnotationView.DragState, animated: Bool) { dragState = newDragState }

    /// Where a drag of the view stands.
    public enum DragState: UInt, Sendable {
        case none = 0, starting, dragging, canceling, ending
    }
}

/// How strongly an annotation view asks to be shown when it collides with others.
public struct MKFeatureDisplayPriority: RawRepresentable, Hashable, Comparable, Sendable {
    public let rawValue: Float
    public init(rawValue: Float) { self.rawValue = rawValue }
    public init(_ rawValue: Float) { self.rawValue = rawValue }
    public static let required = MKFeatureDisplayPriority(1000)
    public static let defaultHigh = MKFeatureDisplayPriority(750)
    public static let defaultLow = MKFeatureDisplayPriority(250)
    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// The shape an annotation view uses when deciding whether it collides with another.
public enum MKAnnotationViewCollisionMode: Int, Sendable {
    case rectangle = 0, circle, none
}

/// Whether a marker shows its title or subtitle.
public enum MKFeatureVisibility: Int, Sendable {
    case adaptive = 0, hidden, visible
}

/// Where an annotation view sits among the others, higher in front.
public struct MKAnnotationViewZPriority: RawRepresentable, Hashable, Comparable, Sendable {
    public let rawValue: Float
    public init(rawValue: Float) { self.rawValue = rawValue }
    public init(_ rawValue: Float) { self.rawValue = rawValue }
    public static let max = MKAnnotationViewZPriority(1000)
    public static let defaultSelected = MKAnnotationViewZPriority(1000)
    public static let defaultUnselected = MKAnnotationViewZPriority(500)
    public static let min = MKAnnotationViewZPriority(0)
    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// An annotation view drawn as a balloon marker.
@preconcurrency @MainActor
open class MKMarkerAnnotationView: MKAnnotationView {
    public required init?(coder: NSCoder) { return nil }
    open var markerTintColor: UIColor?
    open var glyphTintColor: UIColor?
    open var glyphText: String?
    open var glyphImage: UIImage?
    open var selectedGlyphImage: UIImage?
    open var animatesWhenAdded = false
    open var titleVisibility = MKFeatureVisibility.adaptive
    open var subtitleVisibility = MKFeatureVisibility.adaptive
    public required init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
    }
    public override init(frame: CGRect) { super.init(frame: frame) }
}

/// The older pin, drawn as a balloon.
open class MKPinAnnotationView: MKMarkerAnnotationView {
    open var pinTintColor: UIColor? { get { markerTintColor } set { markerTintColor = newValue } }
    open var animatesDrop: Bool { get { animatesWhenAdded } set { animatesWhenAdded = newValue } }
}

/// The annotation for the device's own location; a map view's `userLocation`.
open class MKUserLocation: NSObject, MKAnnotation, @unchecked Sendable {
    /// Nil, because there is no location.
    open internal(set) var location: CLLocation?
    open internal(set) var heading: CLHeading?
    open internal(set) var isUpdating = false
    open var title: String? = "My Location"
    open var subtitle: String?
    open var coordinate: CLLocationCoordinate2D { location?.coordinate ?? kCLLocationCoordinate2DInvalid }
    public override init() { super.init() }
}
