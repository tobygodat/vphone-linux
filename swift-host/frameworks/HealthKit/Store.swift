import CoreLocation
import Foundation
@_spi(Resources) import SwiftUI

public enum HKAuthorizationStatus: Int, Sendable { case notDetermined, sharingDenied, sharingAuthorized }
public enum HKAuthorizationRequestStatus: Int, Sendable { case unknown, shouldRequest, unnecessary }
public enum HKUpdateFrequency: Int, Sendable { case immediate = 1, hourly, daily, weekly }

private func reached(_ call: String, _ note: String) {
    if Thread.isMainThread { MainActor.assumeIsolated { SideEffects.reached(call, note) } } else {
        DispatchQueue.main.async { SideEffects.reached(call, note) }
    }
}
/// iOS answers away from the main thread, too.
private func later(_ work: @escaping @Sendable () -> Void) { DispatchQueue.global().async(execute: work) }

/// A phone whose Health app has no data, and where the person allows an app nothing. As on iOS, an app hears that it was
/// refused only when it writes: reading just finds nothing.
open class HKHealthStore: NSObject, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var asked = Set<String>(), written = Set<String>()

    public override init() {}
    open class func isHealthDataAvailable() -> Bool { true }
    open func supportsHealthRecords() -> Bool { false }
    open func authorizationStatus(for type: HKObjectType) -> HKAuthorizationStatus {
        Self.lock.withLock { Self.written.contains(type.identifier) ? .sharingDenied : .notDetermined }
    }

    private func ask(_ share: Set<HKSampleType>, _ read: Set<HKObjectType>) {
        reached("HKHealthStore.requestAuthorization", "health data is refused")
        Self.lock.withLock {
            Self.written.formUnion(share.map(\.identifier))
            Self.asked.formUnion(share.map(\.identifier) + read.map(\.identifier))
        }
    }
    private func status(_ share: Set<HKSampleType>, _ read: Set<HKObjectType>) -> HKAuthorizationRequestStatus {
        Self.lock.withLock { Self.asked.isSuperset(of: share.map(\.identifier) + read.map(\.identifier)) ? .unnecessary : .shouldRequest }
    }
    /// Success only means that the person was asked.
    open func requestAuthorization(toShare typesToShare: Set<HKSampleType>?, read typesToRead: Set<HKObjectType>?,
                                   completion: @escaping @Sendable (Bool, (any Error)?) -> Void) {
        ask(typesToShare ?? [], typesToRead ?? [])
        later { completion(true, nil) }
    }
    open func requestAuthorization(toShare typesToShare: Set<HKSampleType>, read typesToRead: Set<HKObjectType>) async throws {
        ask(typesToShare, typesToRead)
    }
    open func getRequestStatusForAuthorization(toShare typesToShare: Set<HKSampleType>, read typesToRead: Set<HKObjectType>,
                                               completion: @escaping @Sendable (HKAuthorizationRequestStatus, (any Error)?) -> Void) {
        let status = status(typesToShare, typesToRead)
        later { completion(status, nil) }
    }
    open func statusForAuthorizationRequest(toShare typesToShare: Set<HKSampleType>, read typesToRead: Set<HKObjectType>) async throws -> HKAuthorizationRequestStatus {
        status(typesToShare, typesToRead)
    }

    private func refusal(_ call: String, _ type: HKObjectType?) -> HKError {
        reached("HKHealthStore.\(call)", "nothing is saved, so it fails")
        let known = type.map { authorizationStatus(for: $0) } ?? .sharingDenied
        return HKError(known == .notDetermined ? .errorAuthorizationNotDetermined : .errorAuthorizationDenied)
    }
    private func type(_ object: HKObject?) -> HKObjectType? { (object as? HKSample)?.sampleType }
    open func save(_ object: HKObject, withCompletion completion: @escaping @Sendable (Bool, (any Error)?) -> Void) {
        save([object], withCompletion: completion)
    }
    open func save(_ objects: [HKObject], withCompletion completion: @escaping @Sendable (Bool, (any Error)?) -> Void) {
        let error = refusal("save", type(objects.first))
        later { completion(false, error) }
    }
    open func save(_ object: HKObject) async throws { throw refusal("save", type(object)) }
    open func save(_ objects: [HKObject]) async throws { throw refusal("save", type(objects.first)) }
    open func delete(_ object: HKObject, withCompletion completion: @escaping @Sendable (Bool, (any Error)?) -> Void) {
        let error = refusal("delete", type(object))
        later { completion(false, error) }
    }
    open func delete(_ object: HKObject) async throws { throw refusal("delete", type(object)) }

    open func execute(_ query: HKQuery) {
        reached("HKHealthStore.execute", "there is no health data, so a query finds nothing")
        later { query.answer() }
    }
    open func stop(_ query: HKQuery) {}
    open func enableBackgroundDelivery(for type: HKObjectType, frequency: HKUpdateFrequency, withCompletion completion: @escaping @Sendable (Bool, (any Error)?) -> Void) {
        later { completion(true, nil) }
    }
    open func disableBackgroundDelivery(for type: HKObjectType, withCompletion completion: @escaping @Sendable (Bool, (any Error)?) -> Void) {
        later { completion(true, nil) }
    }
    open func disableAllBackgroundDelivery(completion: @escaping @Sendable (Bool, (any Error)?) -> Void) { later { completion(true, nil) } }
}

/// Collects a route and saves none.
open class HKWorkoutRouteBuilder: NSObject, @unchecked Sendable {
    public init(healthStore: HKHealthStore, device: HKDevice?) {}
    open func insertRouteData(_ routeData: [CLLocation], completion: @escaping @Sendable (Bool, (any Error)?) -> Void) {
        later { completion(false, HKError(.errorAuthorizationDenied)) }
    }
    open func insertRouteData(_ routeData: [CLLocation]) async throws { throw HKError(.errorAuthorizationDenied) }
    @discardableResult open func finishRoute(with workout: HKWorkout, metadata: [String: Any]?) async throws -> HKWorkoutRoute {
        throw HKError(.errorAuthorizationDenied)
    }
    open func finishRoute(with workout: HKWorkout, metadata: [String: Any]?, completion: @escaping @Sendable (HKWorkoutRoute?, (any Error)?) -> Void) {
        later { completion(nil, HKError(.errorAuthorizationDenied)) }
    }
    open func discard() {}
}

public enum HKWorkoutSessionLocationType: Int, Sendable { case unknown = 1, indoor, outdoor }
public enum HKWorkoutSwimmingLocationType: Int, Sendable { case unknown, pool, openWater }
open class HKWorkoutConfiguration: NSObject, @unchecked Sendable {
    open var activityType = HKWorkoutActivityType.other
    open var locationType = HKWorkoutSessionLocationType.unknown
    open var swimmingLocationType = HKWorkoutSwimmingLocationType.unknown
    open var lapLength: HKQuantity?
    public override init() {}
}

/// Takes the times of a workout. Its samples and the workout itself are refused, as with `HKHealthStore.save`.
open class HKWorkoutBuilder: NSObject, @unchecked Sendable {
    public typealias Done = @Sendable (Bool, (any Error)?) -> Void
    public let device: HKDevice?
    public let workoutConfiguration: HKWorkoutConfiguration
    public private(set) var startDate, endDate: Date?
    private let store: HKHealthStore
    public init(healthStore: HKHealthStore, configuration: HKWorkoutConfiguration, device: HKDevice?) {
        (store, workoutConfiguration, self.device) = (healthStore, configuration, device)
    }
    open func beginCollection(withStart startDate: Date, completion: @escaping Done) {
        self.startDate = startDate
        later { completion(true, nil) }
    }
    open func beginCollection(at startDate: Date) async throws { self.startDate = startDate }
    open func endCollection(withEnd endDate: Date, completion: @escaping Done) {
        self.endDate = endDate
        later { completion(true, nil) }
    }
    open func endCollection(at endDate: Date) async throws { self.endDate = endDate }
    open func add(_ samples: [HKSample], completion: @escaping Done) { store.save(samples, withCompletion: completion) }
    open func addSamples(_ samples: [HKSample]) async throws { try await store.save(samples) }
    open func finishWorkout(completion: @escaping @Sendable (HKWorkout?, (any Error)?) -> Void) {
        store.save([]) { _, error in completion(nil, error) }
    }
    @discardableResult open func finishWorkout() async throws -> HKWorkout? {
        try await store.save([])
        return nil
    }
    open func discardWorkout() {}
    open func elapsedTime(at date: Date) -> TimeInterval { startDate.map { max(0, min(date, endDate ?? date).timeIntervalSince($0)) } ?? 0 }
}
