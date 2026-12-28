import Foundation

open class CLPlacemark: NSObject, @unchecked Sendable {
    open var location: CLLocation? { nil }
    open var region: CLRegion? { nil }
    open var timeZone: TimeZone? { nil }
    open var name: String? { nil }
    open var thoroughfare: String? { nil }
    open var subThoroughfare: String? { nil }
    open var locality: String? { nil }
    open var subLocality: String? { nil }
    open var administrativeArea: String? { nil }
    open var subAdministrativeArea: String? { nil }
    open var postalCode: String? { nil }
    open var isoCountryCode: String? { nil }
    open var country: String? { nil }
    open var inlandWater: String? { nil }
    open var ocean: String? { nil }
    open var areasOfInterest: [String]? { nil }
}

public typealias CLGeocodeCompletionHandler = ([CLPlacemark]?, (any Error)?) -> Void

/// Every search fails as it does without a network.
open class CLGeocoder: NSObject, @unchecked Sendable {
    open var isGeocoding: Bool { false }
    open func cancelGeocode() {}

    open func reverseGeocodeLocation(_ location: CLLocation, completionHandler: @escaping CLGeocodeCompletionHandler) { answer(completionHandler) }
    open func reverseGeocodeLocation(_ location: CLLocation, preferredLocale locale: Locale?, completionHandler: @escaping CLGeocodeCompletionHandler) {
        answer(completionHandler)
    }
    open func geocodeAddressString(_ address: String, completionHandler: @escaping CLGeocodeCompletionHandler) { answer(completionHandler) }
    open func geocodeAddressString(_ address: String, in region: CLRegion?, completionHandler: @escaping CLGeocodeCompletionHandler) { answer(completionHandler) }
    open func geocodeAddressString(_ address: String, in region: CLRegion?, preferredLocale locale: Locale?,
                                   completionHandler: @escaping CLGeocodeCompletionHandler) { answer(completionHandler) }

    open func reverseGeocodeLocation(_ location: CLLocation) async throws -> [CLPlacemark] { try fail() }
    open func reverseGeocodeLocation(_ location: CLLocation, preferredLocale locale: Locale?) async throws -> [CLPlacemark] { try fail() }
    open func geocodeAddressString(_ address: String) async throws -> [CLPlacemark] { try fail() }
    open func geocodeAddressString(_ address: String, in region: CLRegion?) async throws -> [CLPlacemark] { try fail() }
    open func geocodeAddressString(_ address: String, in region: CLRegion?, preferredLocale locale: Locale?) async throws -> [CLPlacemark] { try fail() }

    private func fail() throws -> [CLPlacemark] {
        reached("CLGeocoder", "there are no maps to search, so it failed with CLError.network")
        throw CLError(.network)
    }
    private func answer(_ handler: @escaping CLGeocodeCompletionHandler) {
        nonisolated(unsafe) let handler = handler
        Task { @MainActor in
            do { handler(try self.fail(), nil) } catch { handler(nil, error) }
        }
    }
}
