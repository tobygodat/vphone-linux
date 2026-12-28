import CoreLocation
import Foundation
import WebFoundation

extension HKQuantityTypeIdentifier {
    public static let distanceCrossCountrySkiing = Self("HKQuantityTypeIdentifierDistanceCrossCountrySkiing")
    public static let distanceRowing = Self("HKQuantityTypeIdentifierDistanceRowing")
    public static let distancePaddleSports = Self("HKQuantityTypeIdentifierDistancePaddleSports")
    public static let distanceSkatingSports = Self("HKQuantityTypeIdentifierDistanceSkatingSports")
}

public enum HKWorkoutActivityType: UInt, Sendable {
    case cycling = 13, golf = 21, hiking = 24, paddleSports = 31, rowing = 35, running = 37
    case skatingSports = 39, swimming = 46, walking = 52, crossCountrySkiing = 60, downhillSkiing = 61
    case snowboarding = 67, wheelchairWalkPace = 70, wheelchairRunPace = 71, swimBikeRun = 82, other = 3000
}

public final class HKDevice: NSObject, Sendable {}
public final class HKWorkoutEvent: NSObject, Sendable {}

public final class HKWorkout: HKSample, @unchecked Sendable {
    public let workoutActivityType: HKWorkoutActivityType
    public let duration: TimeInterval
    public let workoutEvents: [HKWorkoutEvent]?
    public let totalEnergyBurned: HKQuantity?
    public let totalDistance: HKQuantity?
    public let device: HKDevice?

    public init(activityType: HKWorkoutActivityType, start: Date, end: Date, duration: TimeInterval = 0,
                workoutEvents: [HKWorkoutEvent]? = nil, totalEnergyBurned: HKQuantity? = nil,
                totalDistance: HKQuantity? = nil, device: HKDevice? = nil, metadata: [String: Any]? = nil) {
        workoutActivityType = activityType
        self.duration = duration == 0 ? end.timeIntervalSince(start) : duration
        self.workoutEvents = workoutEvents
        self.totalEnergyBurned = totalEnergyBurned
        self.totalDistance = totalDistance
        self.device = device
        super.init(sampleType: .workoutType(), startDate: start, endDate: end, metadata: metadata)
    }
}

public final class HKSeriesType: HKSampleType, @unchecked Sendable {
    public static func workoutRoute() -> HKSeriesType { HKSeriesType(identifier: "HKWorkoutRouteTypeIdentifier") }
}

public final class HKWorkoutRoute: HKSample, @unchecked Sendable {}

private func unavailable(_ call: String) -> HKError {
    _vphoneReport(call, "there is no health data")
    return HKError(.errorHealthDataUnavailable)
}

public final class HKWorkoutRouteBuilder: Sendable {
    public init(healthStore: HKHealthStore, device: HKDevice?) {}
    public func insertRouteData(_ routeData: [CLLocation]) async throws {
        throw unavailable("HKWorkoutRouteBuilder.insertRouteData")
    }
    public func finishRoute(with workout: HKWorkout, metadata: [String: Any]?) async throws -> HKWorkoutRoute {
        throw unavailable("HKWorkoutRouteBuilder.finishRoute")
    }
}

public enum HKUpdateFrequency: Int, Sendable {
    case immediate = 1, hourly, daily, weekly
}

extension HKHealthStore {
    public func statusForAuthorizationRequest(toShare share: Set<HKSampleType>, read: Set<HKObjectType>) async throws -> HKAuthorizationRequestStatus {
        throw unavailable("HKHealthStore.statusForAuthorizationRequest")
    }

    public func enableBackgroundDelivery(for type: HKObjectType, frequency: HKUpdateFrequency,
                                         withCompletion completion: @escaping (Bool, Error?) -> Void) {
        let handler = _Carried(completion)
        let error = unavailable("HKHealthStore.enableBackgroundDelivery")
        Task { @MainActor in handler.value(false, error) }
    }
}

extension HKQuery {
    public static func predicateForObjects(from workout: HKWorkout) -> NSPredicate { NSPredicate(value: false) }

    public static func predicateForObjects(with uuids: Set<UUID>) -> NSPredicate {
        NSPredicate { object, _ in
            guard let sample = object as? HKObject else { return false }
            return uuids.contains(sample.uuid)
        }
    }
}

public final class HKQueryAnchor: NSObject, Sendable {}
public final class HKDeletedObject: NSObject, Sendable {}

public final class HKAnchoredObjectQuery: HKQuery, @unchecked Sendable {
    public typealias ResultsHandler = (HKAnchoredObjectQuery, [HKSample]?, [HKDeletedObject]?, HKQueryAnchor?, Error?) -> Void
    private let handler: ResultsHandler
    public let limit: Int

    public init(type: HKSampleType, predicate: NSPredicate?, anchor: HKQueryAnchor?, limit: Int,
                resultsHandler: @escaping ResultsHandler) {
        self.limit = limit
        handler = resultsHandler
        super.init(objectType: type, predicate: predicate)
    }

    override func _fail() {
        Task { @MainActor in self.handler(self, nil, nil, nil, HKError(.errorHealthDataUnavailable)) }
    }
}

public final class HKWorkoutRouteQuery: HKQuery, @unchecked Sendable {
    public typealias ResultsHandler = (HKWorkoutRouteQuery, [CLLocation]?, Bool, Error?) -> Void
    private let handler: ResultsHandler

    public init(route: HKWorkoutRoute, dataHandler: @escaping ResultsHandler) {
        handler = dataHandler
        super.init(objectType: HKSeriesType.workoutRoute(), predicate: nil)
    }

    override func _fail() {
        Task { @MainActor in self.handler(self, nil, true, HKError(.errorHealthDataUnavailable)) }
    }
}

public typealias HKObserverQueryCompletionHandler = () -> Void

public final class HKObserverQuery: HKQuery, @unchecked Sendable {
    public typealias UpdateHandler = (HKObserverQuery, @escaping HKObserverQueryCompletionHandler, Error?) -> Void
    private let handler: UpdateHandler

    public init(sampleType: HKSampleType, predicate: NSPredicate?, updateHandler: @escaping UpdateHandler) {
        handler = updateHandler
        super.init(objectType: sampleType, predicate: predicate)
    }

    override func _fail() {
        Task { @MainActor in self.handler(self, {}, HKError(.errorHealthDataUnavailable)) }
    }
}

public struct HKStatisticsOptions: OptionSet, Sendable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let cumulativeSum = Self(rawValue: 1 << 4)
}

public struct HKStatistics: Sendable {
    public let startDate: Date
    public let endDate: Date
    public func sumQuantity() -> HKQuantity? { nil }
}

public struct HKStatisticsCollection: Sendable {
    public func enumerateStatistics(from start: Date, to end: Date, with block: (HKStatistics, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}

public final class HKStatisticsQuery: HKQuery, @unchecked Sendable {
    public typealias CompletionHandler = (HKStatisticsQuery, HKStatistics?, Error?) -> Void
    private let handler: CompletionHandler
    public let options: HKStatisticsOptions

    public init(quantityType: HKQuantityType, quantitySamplePredicate: NSPredicate?, options: HKStatisticsOptions = [],
                completionHandler: @escaping CompletionHandler) {
        self.options = options
        handler = completionHandler
        super.init(objectType: quantityType, predicate: quantitySamplePredicate)
    }

    override func _fail() {
        Task { @MainActor in self.handler(self, nil, HKError(.errorHealthDataUnavailable)) }
    }
}

public final class HKStatisticsCollectionQuery: HKQuery, @unchecked Sendable {
    public let options: HKStatisticsOptions
    public let anchorDate: Date
    public let intervalComponents: DateComponents
    public var initialResultsHandler: ((HKStatisticsCollectionQuery, HKStatisticsCollection?, Error?) -> Void)?

    public init(quantityType: HKQuantityType, quantitySamplePredicate: NSPredicate?, options: HKStatisticsOptions = [],
                anchorDate: Date, intervalComponents: DateComponents) {
        self.options = options
        self.anchorDate = anchorDate
        self.intervalComponents = intervalComponents
        super.init(objectType: quantityType, predicate: quantitySamplePredicate)
    }

    override func _fail() {
        let handler = _Carried(initialResultsHandler)
        Task { @MainActor in handler.value?(self, nil, HKError(.errorHealthDataUnavailable)) }
    }
}
