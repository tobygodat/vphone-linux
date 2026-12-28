import Foundation
@_spi(Resources) import CoreLocation
@_spi(Resources) import UIKit

/// Equal when the same object, as `NSObject` makes a map item on Apple platforms.
extension MKMapItem: Hashable {
    public static func == (lhs: MKMapItem, rhs: MKMapItem) -> Bool { lhs === rhs }
    public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}

/// A place on the map: a placemark and what is known about the place there.
public final class MKMapItem: @unchecked Sendable {
    public let placemark: MKPlacemark
    public var name: String?
    public var phoneNumber: String?
    public var url: URL?
    public var timeZone: TimeZone?
    public var pointOfInterestCategory: MKPointOfInterestCategory?
    /// The place's address (iOS 26): the one an item was made with, or its placemark's.
    public var address: MKAddress?
    /// True only for the item `forCurrentLocation()` makes.
    public let isCurrentLocation: Bool
    public var coordinate: CLLocationCoordinate2D { placemark.coordinate }
    /// Where the place is (iOS 26), from its placemark.
    public var location: CLLocation {
        placemark.location ?? CLLocation(latitude: kCLLocationCoordinate2DInvalid.latitude, longitude: kCLLocationCoordinate2DInvalid.longitude)
    }

    public init(coordinate: CLLocationCoordinate2D, name: String? = nil) {
        placemark = MKPlacemark(coordinate: coordinate)
        self.name = name
        isCurrentLocation = false
    }
    public init(placemark: MKPlacemark) {
        self.placemark = placemark
        name = placemark.name
        address = MKAddress(placemark: placemark)
        isCurrentLocation = false
    }
    /// An item at a location with an address (iOS 26), whose placemark has no address parts. The
    /// item's `location` is that location, with its altitude, accuracies and timestamp.
    public init(location: CLLocation, address: MKAddress?) {
        placemark = MKPlacemark(location: location)
        self.address = address
        isCurrentLocation = false
    }
    private init(currentLocation placemark: MKPlacemark) {
        self.placemark = placemark
        name = "My Location"
        isCurrentLocation = true
    }
    /// The device's location, as a map item that the Maps app would resolve when opened. It has
    /// no location here.
    public static func forCurrentLocation() -> MKMapItem {
        MKMapItem(currentLocation: MKPlacemark(placemark: CLPlacemark(location: nil)))
    }

    /// Records Apple's web link for the item, as if Maps had opened it.
    @MainActor @discardableResult public func openInMaps(launchOptions: [String: Any]? = nil) -> Bool {
        Self.openMaps(with: [self], launchOptions: launchOptions)
    }

    @MainActor @discardableResult public class func openMaps(with mapItems: [MKMapItem], launchOptions: [String: Any]? = nil) -> Bool {
        guard let url = link(for: mapItems, options: launchOptions ?? [:]) else { return false }
        _reached("MKMapItem.openInMaps", "Maps does not open")
        UIApplication.shared.open(url)
        return true
    }

    private static func link(for items: [MKMapItem], options: [String: Any]) -> URL? {
        func point(_ item: MKMapItem?) -> String? {
            guard let item, !item.isCurrentLocation, CLLocationCoordinate2DIsValid(item.coordinate) else { return nil }
            return "\(item.coordinate.latitude),\(item.coordinate.longitude)"
        }
        var link = URLComponents(string: "https://maps.apple.com/")!
        if let mode = options[MKLaunchOptionsDirectionsModeKey] as? String {
            guard let end = point(items.last) else { return nil }
            let flags = [MKLaunchOptionsDirectionsModeDriving: "d", MKLaunchOptionsDirectionsModeWalking: "w",
                         MKLaunchOptionsDirectionsModeTransit: "r", MKLaunchOptionsDirectionsModeCycling: "c"]
            link.queryItems = [("saddr", items.count > 1 ? point(items[0]) : nil), ("daddr", end), ("dirflg", flags[mode])]
                .compactMap { name, value in value.map { URLQueryItem(name: name, value: $0) } }
        } else {
            guard let first = items.first, let place = point(first) else { return nil }
            link.queryItems = [URLQueryItem(name: "ll", value: place)] + (first.name.map { [URLQueryItem(name: "q", value: $0)] } ?? [])
        }
        return link.url
    }
}

// The keys of `openInMaps(launchOptions:)` and the directions modes, as Apple names them.
public let MKLaunchOptionsDirectionsModeKey = "MKLaunchOptionsDirectionsMode"
public let MKLaunchOptionsMapTypeKey = "MKLaunchOptionsMapType"
public let MKLaunchOptionsShowsTrafficKey = "MKLaunchOptionsShowsTraffic"
public let MKLaunchOptionsMapCenterKey = "MKLaunchOptionsMapCenter"
public let MKLaunchOptionsMapSpanKey = "MKLaunchOptionsMapSpan"
public let MKLaunchOptionsCameraKey = "MKLaunchOptionsCamera"
public let MKLaunchOptionsDirectionsModeDefault = "MKLaunchOptionsDirectionsModeDefault"
public let MKLaunchOptionsDirectionsModeDriving = "MKLaunchOptionsDirectionsModeDriving"
public let MKLaunchOptionsDirectionsModeWalking = "MKLaunchOptionsDirectionsModeWalking"
public let MKLaunchOptionsDirectionsModeTransit = "MKLaunchOptionsDirectionsModeTransit"
public let MKLaunchOptionsDirectionsModeCycling = "MKLaunchOptionsDirectionsModeCycling"

/// A placemark that a map shows: a `CLPlacemark` with a coordinate and a title, as Apple's is.
open class MKPlacemark: CLPlacemark, @unchecked Sendable {
    public init(coordinate: CLLocationCoordinate2D) {
        super.init(location: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude))
    }
    /// A placemark with no address parts at a location, kept as it is (`MKMapItem(location:address:)`).
    init(location: CLLocation) {
        super.init(location: location)
    }
    /// A placemark at a coordinate with the address parts an address dictionary holds (the keys of
    /// Contacts' postal address: Name, Street, City, State, ZIP, Country, CountryCode, SubLocality
    /// and SubAdministrativeArea).
    public init(coordinate: CLLocationCoordinate2D, addressDictionary: [String: Any]?) {
        let address = addressDictionary ?? [:]
        func part(_ key: String) -> String? { address[key] as? String }
        super.init(location: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude), name: part("Name"),
                   thoroughfare: part("Street"), locality: part("City"), subLocality: part("SubLocality"),
                   administrativeArea: part("State"), subAdministrativeArea: part("SubAdministrativeArea"),
                   postalCode: part("ZIP"), isoCountryCode: part("CountryCode"), country: part("Country"))
    }
    public init(placemark: CLPlacemark) {
        super.init(location: placemark.location, region: placemark.region, timeZone: placemark.timeZone, name: placemark.name,
                   thoroughfare: placemark.thoroughfare, subThoroughfare: placemark.subThoroughfare, locality: placemark.locality,
                   subLocality: placemark.subLocality, administrativeArea: placemark.administrativeArea,
                   subAdministrativeArea: placemark.subAdministrativeArea, postalCode: placemark.postalCode,
                   isoCountryCode: placemark.isoCountryCode, country: placemark.country, inlandWater: placemark.inlandWater,
                   ocean: placemark.ocean, areasOfInterest: placemark.areasOfInterest)
    }

    open var coordinate: CLLocationCoordinate2D { location?.coordinate ?? kCLLocationCoordinate2DInvalid }
    open var countryCode: String? { isoCountryCode }
    /// The address on one line, as a map's callout shows it: the street with its number, then the
    /// town, the state with the postal code, and the country. Nil when the placemark has no address.
    open var title: String? {
        var street = subThoroughfare ?? ""
        if let thoroughfare { street += street.isEmpty ? thoroughfare : " " + thoroughfare }
        var state = administrativeArea ?? ""
        if let postalCode { state += state.isEmpty ? postalCode : " " + postalCode }
        let parts = [street, locality ?? "", state, country ?? ""].filter { !$0.isEmpty }
        guard !parts.isEmpty else { return name }
        var text = ""
        for part in parts { text += text.isEmpty ? part : ", " + part }
        return text
    }
    open var subtitle: String? { nil }
}

