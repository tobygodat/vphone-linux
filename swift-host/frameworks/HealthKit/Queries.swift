import CoreLocation
import Foundation

public let HKObjectQueryNoLimit = 0
public struct HKQueryOptions: OptionSet, Sendable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let strictStartDate = Self(rawValue: 1), strictEndDate = Self(rawValue: 2)
}
open class HKQueryAnchor: NSObject, @unchecked Sendable {
    public init(fromValue value: Int) {}
}

/// A question to an empty store. The predicates take everything, because there is nothing to leave out.
open class HKQuery: NSObject, @unchecked Sendable {
    public let objectType: HKObjectType?
    public let predicate: NSPredicate?
    init(_ objectType: HKObjectType?, _ predicate: NSPredicate?) { (self.objectType, self.predicate) = (objectType, predicate) }
    /// Tells the app what was found, away from the main thread.
    func answer() {}

    open class func predicateForSamples(withStart startDate: Date?, end endDate: Date?, options: HKQueryOptions = []) -> NSPredicate { NSPredicate(value: true) }
    open class func predicateForObjects(from workout: HKWorkout) -> NSPredicate { NSPredicate(value: true) }
    open class func predicateForObjects(from source: HKSource) -> NSPredicate { NSPredicate(value: true) }
    open class func predicateForObjects(from sources: Set<HKSource>) -> NSPredicate { NSPredicate(value: true) }
    open class func predicateForObjects(with uuids: Set<UUID>) -> NSPredicate { NSPredicate(value: true) }
    open class func predicateForObject(with uuid: UUID) -> NSPredicate { NSPredicate(value: true) }
    open class func predicateForWorkouts(with activityType: HKWorkoutActivityType) -> NSPredicate { NSPredicate(value: true) }
}

open class HKSampleQuery: HKQuery, @unchecked Sendable {
    public let limit: Int
    public let sortDescriptors: [NSSortDescriptor]?
    private let found: @Sendable (HKSampleQuery, [HKSample]?, (any Error)?) -> Void
    public init(sampleType: HKSampleType, predicate: NSPredicate?, limit: Int, sortDescriptors: [NSSortDescriptor]?,
                resultsHandler: @escaping @Sendable (HKSampleQuery, [HKSample]?, (any Error)?) -> Void) {
        (self.limit, self.sortDescriptors, found) = (limit, sortDescriptors, resultsHandler)
        super.init(sampleType, predicate)
    }
    override func answer() { found(self, [], nil) }
}

open class HKAnchoredObjectQuery: HKQuery, @unchecked Sendable {
    public typealias Handler = @Sendable (HKAnchoredObjectQuery, [HKSample]?, [HKDeletedObject]?, HKQueryAnchor?, (any Error)?) -> Void
    private let found: Handler
    /// Never called, because nothing is ever added.
    open var updateHandler: Handler?
    public init(type: HKSampleType, predicate: NSPredicate?, anchor: HKQueryAnchor?, limit: Int, resultsHandler: @escaping Handler) {
        found = resultsHandler
        super.init(type, predicate)
    }
    override func answer() { found(self, [], [], HKQueryAnchor(fromValue: 0), nil) }
}

open class HKObserverQuery: HKQuery, @unchecked Sendable {
    private let changed: @Sendable (HKObserverQuery, @escaping () -> Void, (any Error)?) -> Void
    public init(sampleType: HKSampleType, predicate: NSPredicate?,
                updateHandler: @escaping @Sendable (HKObserverQuery, @escaping () -> Void, (any Error)?) -> Void) {
        changed = updateHandler
        super.init(sampleType, predicate)
    }
    /// iOS calls once at the start.
    override func answer() { changed(self, {}, nil) }
}

public struct HKStatisticsOptions: OptionSet, Sendable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let separateBySource = Self(rawValue: 1), discreteAverage = Self(rawValue: 2), discreteMin = Self(rawValue: 4)
    public static let discreteMax = Self(rawValue: 8), cumulativeSum = Self(rawValue: 16), mostRecent = Self(rawValue: 32), duration = Self(rawValue: 64)
}
/// Without samples, so without a value.
open class HKStatistics: NSObject, @unchecked Sendable {
    public let quantityType: HKQuantityType
    public let startDate, endDate: Date
    init(_ quantityType: HKQuantityType, _ startDate: Date, _ endDate: Date) {
        (self.quantityType, self.startDate, self.endDate) = (quantityType, startDate, endDate)
    }
    open var sources: [HKSource]? { nil }
    open func sumQuantity() -> HKQuantity? { nil }
    open func averageQuantity() -> HKQuantity? { nil }
    open func minimumQuantity() -> HKQuantity? { nil }
    open func maximumQuantity() -> HKQuantity? { nil }
    open func mostRecentQuantity() -> HKQuantity? { nil }
    open func duration() -> HKQuantity? { nil }
}
open class HKStatisticsQuery: HKQuery, @unchecked Sendable {
    private let found: @Sendable (HKStatisticsQuery, HKStatistics?, (any Error)?) -> Void
    public init(quantityType: HKQuantityType, quantitySamplePredicate: NSPredicate?, options: HKStatisticsOptions = [],
                completionHandler: @escaping @Sendable (HKStatisticsQuery, HKStatistics?, (any Error)?) -> Void) {
        found = completionHandler
        super.init(quantityType, quantitySamplePredicate)
    }
    override func answer() { found(self, nil, HKError(.errorNoData)) }
}
open class HKStatisticsCollection: NSObject, @unchecked Sendable {
    override init() {}
    open func enumerateStatistics(from startDate: Date, to endDate: Date, with block: (HKStatistics, UnsafeMutablePointer<Bool>) -> Void) {}
    open func statistics() -> [HKStatistics] { [] }
    open func statistics(for date: Date) -> HKStatistics? { nil }
    open func sources() -> Set<HKSource> { [] }
}
open class HKStatisticsCollectionQuery: HKQuery, @unchecked Sendable {
    public let anchorDate: Date
    public let intervalComponents: DateComponents
    public let options: HKStatisticsOptions
    open var initialResultsHandler: (@Sendable (HKStatisticsCollectionQuery, HKStatisticsCollection?, (any Error)?) -> Void)?
    /// Never called, because nothing is ever added.
    open var statisticsUpdateHandler: (@Sendable (HKStatisticsCollectionQuery, HKStatistics?, HKStatisticsCollection?, (any Error)?) -> Void)?
    public init(quantityType: HKQuantityType, quantitySamplePredicate: NSPredicate?, options: HKStatisticsOptions = [],
                anchorDate: Date, intervalComponents: DateComponents) {
        (self.anchorDate, self.intervalComponents, self.options) = (anchorDate, intervalComponents, options)
        super.init(quantityType, quantitySamplePredicate)
    }
    override func answer() { initialResultsHandler?(self, HKStatisticsCollection(), nil) }
}

open class HKWorkoutRouteQuery: HKQuery, @unchecked Sendable {
    private let found: @Sendable (HKWorkoutRouteQuery, [CLLocation]?, Bool, (any Error)?) -> Void
    public init(route: HKWorkoutRoute, dataHandler: @escaping @Sendable (HKWorkoutRouteQuery, [CLLocation]?, Bool, (any Error)?) -> Void) {
        found = dataHandler
        super.init(HKSeriesType.workoutRoute(), nil)
    }
    override func answer() { found(self, [], true, nil) }
}
