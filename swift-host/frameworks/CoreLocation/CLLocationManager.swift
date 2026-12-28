@_spi(Resources) import SwiftUI

/// The manager's callbacks, each with an empty default (they are optional on Apple platforms).
public protocol CLLocationManagerDelegate: NSObjectProtocol {
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager)
    func locationManager(_ manager: CLLocationManager, didChangeAuthorization status: CLAuthorizationStatus)
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation])
    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error)
    func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading)
    func locationManagerShouldDisplayHeadingCalibration(_ manager: CLLocationManager) -> Bool
    func locationManager(_ manager: CLLocationManager, didDetermineState state: CLRegionState, for region: CLRegion)
    func locationManager(_ manager: CLLocationManager, didRange beacons: [CLBeacon], satisfying beaconConstraint: CLBeaconIdentityConstraint)
    func locationManager(_ manager: CLLocationManager, didFailRangingFor beaconConstraint: CLBeaconIdentityConstraint, error: any Error)
    func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion)
    func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion)
    func locationManager(_ manager: CLLocationManager, monitoringDidFailFor region: CLRegion?, withError error: any Error)
    func locationManager(_ manager: CLLocationManager, didStartMonitoringFor region: CLRegion)
    func locationManagerDidPauseLocationUpdates(_ manager: CLLocationManager)
    func locationManagerDidResumeLocationUpdates(_ manager: CLLocationManager)
    func locationManager(_ manager: CLLocationManager, didFinishDeferredUpdatesWithError error: (any Error)?)
    func locationManager(_ manager: CLLocationManager, didVisit visit: CLVisit)
}

extension CLLocationManagerDelegate {
    public func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {}
    public func locationManager(_ manager: CLLocationManager, didChangeAuthorization status: CLAuthorizationStatus) {}
    public func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {}
    public func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {}
    public func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {}
    public func locationManagerShouldDisplayHeadingCalibration(_ manager: CLLocationManager) -> Bool { false }
    public func locationManager(_ manager: CLLocationManager, didDetermineState state: CLRegionState, for region: CLRegion) {}
    public func locationManager(_ manager: CLLocationManager, didRange beacons: [CLBeacon], satisfying beaconConstraint: CLBeaconIdentityConstraint) {}
    public func locationManager(_ manager: CLLocationManager, didFailRangingFor beaconConstraint: CLBeaconIdentityConstraint, error: any Error) {}
    public func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {}
    public func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {}
    public func locationManager(_ manager: CLLocationManager, monitoringDidFailFor region: CLRegion?, withError error: any Error) {}
    public func locationManager(_ manager: CLLocationManager, didStartMonitoringFor region: CLRegion) {}
    public func locationManagerDidPauseLocationUpdates(_ manager: CLLocationManager) {}
    public func locationManagerDidResumeLocationUpdates(_ manager: CLLocationManager) {}
    public func locationManager(_ manager: CLLocationManager, didFinishDeferredUpdatesWithError error: (any Error)?) {}
    public func locationManager(_ manager: CLLocationManager, didVisit visit: CLVisit) {}
}

/// Says once that an app reached something that has nothing real behind it. Apps may ask from any thread.
@_spi(Resources) public func _reached(_ call: String, _ note: String) {
    guard Thread.isMainThread else { return DispatchQueue.main.async { SideEffects.reached(call, note) } }
    MainActor.assumeIsolated { SideEffects.reached(call, note) }
}

/// Carries a value to a callback on the main actor.
@_spi(Resources) public final class _Carried<Value>: @unchecked Sendable {
    public let value: Value
    public init(_ value: Value) { self.value = value }
}

private final class Weak: @unchecked Sendable {
    weak var manager: CLLocationManager?
    init(_ manager: CLLocationManager) { self.manager = manager }
}

/// Behaves as if the person refused: a request for permission is denied, and so is every location. Callbacks arrive on
/// the main actor after the call that caused them returns.
open class CLLocationManager: NSObject {
    /// A new delegate hears of the permission at once.
    open weak var delegate: (any CLLocationManagerDelegate)? { didSet { if delegate != nil { reportPermission() } } }

    open var desiredAccuracy = kCLLocationAccuracyBest
    open var distanceFilter = kCLDistanceFilterNone
    open var activityType = CLActivityType.other
    open var allowsBackgroundLocationUpdates = false
    open var pausesLocationUpdatesAutomatically = true
    open var showsBackgroundLocationIndicator = false
    open var headingFilter: CLLocationDegrees = 1
    open var headingOrientation = CLDeviceOrientation.portrait

    open var location: CLLocation? { nil }
    open var heading: CLHeading? { nil }
    open var authorizationStatus: CLAuthorizationStatus { Self.permission }
    open var accuracyAuthorization: CLAccuracyAuthorization { .fullAccuracy }
    open var isAuthorizedForWidgetUpdates: Bool { false }
    open var monitoredRegions: Set<CLRegion> { [] }
    open var rangedBeaconConstraints: Set<CLBeaconIdentityConstraint> { [] }
    open var maximumRegionMonitoringDistance: CLLocationDistance { -1 }

    public override init() {
        super.init()
        Self.managers.removeAll { $0.manager == nil }
        Self.managers.append(Weak(self))
    }

    open class func locationServicesEnabled() -> Bool { true }
    open class func authorizationStatus() -> CLAuthorizationStatus { permission }
    open class func headingAvailable() -> Bool { false }
    open class func significantLocationChangeMonitoringAvailable() -> Bool { false }
    open class func isMonitoringAvailable(for regionClass: AnyClass) -> Bool { false }
    open class func isRangingAvailable() -> Bool { false }

    open func requestWhenInUseAuthorization() { ask() }
    open func requestAlwaysAuthorization() { ask() }
    open func requestTemporaryFullAccuracyAuthorization(withPurposeKey purposeKey: String, completion: (((any Error)?) -> Void)? = nil) {
        completion?(CLError(.promptDeclined))
    }
    open func requestTemporaryFullAccuracyAuthorization(withPurposeKey purposeKey: String) async throws { throw CLError(.promptDeclined) }

    open func requestLocation() { fail("requestLocation") }
    open func startUpdatingLocation() { fail("startUpdatingLocation") }
    open func stopUpdatingLocation() {}
    open func startMonitoringSignificantLocationChanges() { fail("startMonitoringSignificantLocationChanges") }
    open func stopMonitoringSignificantLocationChanges() {}

    open func startMonitoring(for region: CLRegion) {
        later { $0.delegate?.locationManager($0, monitoringDidFailFor: region, withError: CLError(.regionMonitoringDenied)) }
    }
    open func stopMonitoring(for region: CLRegion) {}
    open func requestState(for region: CLRegion) { later { $0.delegate?.locationManager($0, didDetermineState: .unknown, for: region) } }
    open func startRangingBeacons(satisfying constraint: CLBeaconIdentityConstraint) {
        later { $0.delegate?.locationManager($0, didFailRangingFor: constraint, error: CLError(.rangingUnavailable)) }
    }
    open func stopRangingBeacons(satisfying constraint: CLBeaconIdentityConstraint) {}

    open func startUpdatingHeading() {}
    open func stopUpdatingHeading() {}
    open func dismissHeadingCalibrationDisplay() {}
    open func startMonitoringVisits() {}
    open func stopMonitoringVisits() {}

    nonisolated(unsafe) private static var permission = CLAuthorizationStatus.notDetermined
    nonisolated(unsafe) private static var managers: [Weak] = []

    private func ask() {
        _reached("CLLocationManager", "there is no location")
        // The answer comes after the call, so the delegate has heard of the first status by then.
        later { _ in
            guard Self.permission == .notDetermined else { return }
            Self.permission = .denied
            for box in Self.managers { box.manager?.tellPermission() }
        }
    }

    /// Apple leaves out the older callback where the delegate has the newer one, which Swift on Linux can't tell.
    private func reportPermission() {
        later { $0.tellPermission() }
    }
    private func tellPermission() {
        delegate?.locationManagerDidChangeAuthorization(self)
        delegate?.locationManager(self, didChangeAuthorization: Self.permission)
    }

    private func fail(_ call: String) {
        _reached("CLLocationManager.\(call)", "there is no location")
        later { $0.delegate?.locationManager($0, didFailWithError: CLError(.denied)) }
    }

    private func later(_ body: @escaping (CLLocationManager) -> Void) {
        let manager = Weak(self), body = _Carried(body)
        DispatchQueue.main.async { if let manager = manager.manager { body.value(manager) } }
    }
}
