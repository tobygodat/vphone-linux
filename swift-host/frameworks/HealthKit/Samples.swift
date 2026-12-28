import CoreLocation
import Foundation

open class HKDevice: NSObject, @unchecked Sendable {
    public let name, manufacturer, model, hardwareVersion, firmwareVersion, softwareVersion, localIdentifier, udiDeviceIdentifier: String?
    public init(name: String?, manufacturer: String?, model: String?, hardwareVersion: String?, firmwareVersion: String?,
                softwareVersion: String?, localIdentifier: String?, udiDeviceIdentifier: String?) {
        (self.name, self.manufacturer, self.model, self.hardwareVersion) = (name, manufacturer, model, hardwareVersion)
        (self.firmwareVersion, self.softwareVersion) = (firmwareVersion, softwareVersion)
        (self.localIdentifier, self.udiDeviceIdentifier) = (localIdentifier, udiDeviceIdentifier)
    }
    open class func local() -> HKDevice {
        HKDevice(name: "iPhone", manufacturer: "Apple Inc.", model: "iPhone", hardwareVersion: nil, firmwareVersion: nil,
                 softwareVersion: nil, localIdentifier: nil, udiDeviceIdentifier: nil)
    }
}
open class HKSource: NSObject, @unchecked Sendable {
    public let name, bundleIdentifier: String
    init(name: String, bundleIdentifier: String) { (self.name, self.bundleIdentifier) = (name, bundleIdentifier) }
    open class func `default`() -> HKSource {
        let id = Bundle.main.bundleIdentifier ?? "app"
        return HKSource(name: id.split(separator: ".").last.map(String.init) ?? id, bundleIdentifier: id)
    }
}
open class HKSourceRevision: NSObject, @unchecked Sendable {
    public let source: HKSource
    public let version, productType: String?
    public init(source: HKSource, version: String?) { (self.source, self.version, productType) = (source, version, nil) }
}

/// Everything here is made by the app itself, because nothing is ever saved or read.
open class HKObject: NSObject, @unchecked Sendable {
    public let uuid = UUID()
    public let device: HKDevice?
    public let metadata: [String: Any]?
    init(device: HKDevice?, metadata: [String: Any]?) { (self.device, self.metadata) = (device, metadata) }
    open var sourceRevision: HKSourceRevision { HKSourceRevision(source: .default(), version: nil) }
    open var source: HKSource { .default() }
}
open class HKDeletedObject: NSObject, @unchecked Sendable {
    public let uuid = UUID()
    override init() {}
}
open class HKSample: HKObject, @unchecked Sendable {
    // Not constants, so that a sort descriptor can name them by key path.
    public private(set) var sampleType: HKSampleType
    public private(set) var startDate, endDate: Date
    init(_ sampleType: HKSampleType, _ startDate: Date, _ endDate: Date, _ device: HKDevice?, _ metadata: [String: Any]?) {
        (self.sampleType, self.startDate, self.endDate) = (sampleType, startDate, endDate)
        super.init(device: device, metadata: metadata)
    }
}

open class HKQuantitySample: HKSample, @unchecked Sendable {
    public let quantityType: HKQuantityType
    public let quantity: HKQuantity
    open var count: Int { 1 }
    public init(type quantityType: HKQuantityType, quantity: HKQuantity, start startDate: Date, end endDate: Date,
                device: HKDevice? = nil, metadata: [String: Any]? = nil) {
        (self.quantityType, self.quantity) = (quantityType, quantity)
        super.init(quantityType, startDate, endDate, device, metadata)
    }
}
open class HKCumulativeQuantitySample: HKQuantitySample, @unchecked Sendable {
    open var sumQuantity: HKQuantity { quantity }
}
open class HKCategorySample: HKSample, @unchecked Sendable {
    public let categoryType: HKCategoryType
    public let value: Int
    public init(type categoryType: HKCategoryType, value: Int, start startDate: Date, end endDate: Date,
                device: HKDevice? = nil, metadata: [String: Any]? = nil) {
        (self.categoryType, self.value) = (categoryType, value)
        super.init(categoryType, startDate, endDate, device, metadata)
    }
}
public enum HKCategoryValue: Int, Sendable { case notApplicable = 0 }
public enum HKCategoryValueSleepAnalysis: Int, CaseIterable, Sendable {
    case inBed = 0, asleepUnspecified = 1, awake = 2, asleepCore = 3, asleepDeep = 4, asleepREM = 5
    public static var allAsleepValues: Set<Self> { [.asleepUnspecified, .asleepCore, .asleepDeep, .asleepREM] }
}

public enum HKWorkoutActivityType: UInt, Sendable {
    case americanFootball = 1, archery = 2, australianFootball = 3, badminton = 4, baseball = 5, basketball = 6
    case bowling = 7, boxing = 8, climbing = 9, cricket = 10, crossTraining = 11, curling = 12
    case cycling = 13, dance = 14, danceInspiredTraining = 15, elliptical = 16, equestrianSports = 17, fencing = 18
    case fishing = 19, functionalStrengthTraining = 20, golf = 21, gymnastics = 22, handball = 23, hiking = 24
    case hockey = 25, hunting = 26, lacrosse = 27, martialArts = 28, mindAndBody = 29, mixedMetabolicCardioTraining = 30
    case paddleSports = 31, play = 32, preparationAndRecovery = 33, racquetball = 34, rowing = 35, rugby = 36
    case running = 37, sailing = 38, skatingSports = 39, snowSports = 40, soccer = 41, softball = 42
    case squash = 43, stairClimbing = 44, surfingSports = 45, swimming = 46, tableTennis = 47, tennis = 48
    case trackAndField = 49, traditionalStrengthTraining = 50, volleyball = 51, walking = 52, waterFitness = 53, waterPolo = 54
    case waterSports = 55, wrestling = 56, yoga = 57, barre = 58, coreTraining = 59, crossCountrySkiing = 60
    case downhillSkiing = 61, flexibility = 62, highIntensityIntervalTraining = 63, jumpRope = 64, kickboxing = 65, pilates = 66
    case snowboarding = 67, stairs = 68, stepTraining = 69, wheelchairWalkPace = 70, wheelchairRunPace = 71, taiChi = 72
    case mixedCardio = 73, handCycling = 74, discSports = 75, fitnessGaming = 76, cardioDance = 77, socialDance = 78
    case pickleball = 79, cooldown = 80
    case swimBikeRun = 82, transition = 83, underwaterDiving = 84, other = 3000
}
public enum HKWorkoutEventType: Int, Sendable { case pause = 1, resume, lap, marker, motionPaused, motionResumed, segment, pauseOrResumeRequest }
open class HKWorkoutEvent: NSObject, @unchecked Sendable {
    public let type: HKWorkoutEventType
    public let dateInterval: DateInterval
    public let metadata: [String: Any]?
    public init(type: HKWorkoutEventType, dateInterval: DateInterval, metadata: [String: Any]?) {
        (self.type, self.dateInterval, self.metadata) = (type, dateInterval, metadata)
    }
}

open class HKWorkout: HKSample, @unchecked Sendable {
    public let workoutActivityType: HKWorkoutActivityType
    public let workoutEvents: [HKWorkoutEvent]?
    public let duration: TimeInterval
    public let totalEnergyBurned, totalDistance: HKQuantity?
    init(_ activityType: HKWorkoutActivityType, _ start: Date, _ end: Date, _ duration: TimeInterval, _ events: [HKWorkoutEvent]?,
         _ energy: HKQuantity?, _ distance: HKQuantity?, _ device: HKDevice?, _ metadata: [String: Any]?) {
        (workoutActivityType, self.duration, workoutEvents) = (activityType, duration, events)
        (totalEnergyBurned, totalDistance) = (energy, distance)
        super.init(HKObjectType.workoutType(), start, end, device, metadata)
    }
    public convenience init(activityType: HKWorkoutActivityType, start: Date, end: Date) {
        self.init(activityType, start, end, end.timeIntervalSince(start), nil, nil, nil, nil, nil)
    }
    public convenience init(activityType: HKWorkoutActivityType, start: Date, end: Date, workoutEvents: [HKWorkoutEvent]?,
                            totalEnergyBurned: HKQuantity?, totalDistance: HKQuantity?, device: HKDevice? = nil, metadata: [String: Any]?) {
        self.init(activityType, start, end, end.timeIntervalSince(start), workoutEvents, totalEnergyBurned, totalDistance, device, metadata)
    }
    public convenience init(activityType: HKWorkoutActivityType, start: Date, end: Date, duration: TimeInterval,
                            totalEnergyBurned: HKQuantity?, totalDistance: HKQuantity?, device: HKDevice? = nil, metadata: [String: Any]?) {
        self.init(activityType, start, end, duration, nil, totalEnergyBurned, totalDistance, device, metadata)
    }
}

open class HKSeriesSample: HKSample, @unchecked Sendable {
    open var count: Int { 0 }
}
open class HKWorkoutRoute: HKSeriesSample, @unchecked Sendable {}

public let HKSampleSortIdentifierStartDate = "startDate", HKSampleSortIdentifierEndDate = "endDate"
extension NSSortDescriptor {
    /// Foundation on Linux finds no property by its name. Health data sorts by these two.
    public convenience init(key: String?, ascending: Bool) {
        switch key {
        case HKSampleSortIdentifierStartDate: self.init(keyPath: \HKSample.startDate, ascending: ascending)
        case HKSampleSortIdentifierEndDate: self.init(keyPath: \HKSample.endDate, ascending: ascending)
        default: fatalError("Health samples can't be sorted by '\(key ?? "nil")'. Use HKSampleSortIdentifierStartDate or HKSampleSortIdentifierEndDate.")
        }
    }
}

public let HKPredicateKeyPathStartDate = "startDate", HKPredicateKeyPathEndDate = "endDate", HKPredicateKeyPathUUID = "UUID"
public let HKPredicateKeyPathQuantity = "quantity", HKPredicateKeyPathWorkoutType = "workoutType", HKPredicateKeyPathMetadata = "metadata"
public let HKMetadataKeyWasUserEntered = "HKWasUserEntered", HKMetadataKeyExternalUUID = "HKExternalUUID"
public let HKMetadataKeyTimeZone = "HKTimeZone", HKMetadataKeyIndoorWorkout = "HKIndoorWorkout"
public let HKMetadataKeyMaximumSpeed = "HKMaximumSpeed", HKMetadataKeyAverageSpeed = "HKAverageSpeed"
public let HKMetadataKeyElevationAscended = "HKElevationAscended", HKMetadataKeyWorkoutBrandName = "HKWorkoutBrandName"
public let HKMetadataKeySyncIdentifier = "HKMetadataKeySyncIdentifier", HKMetadataKeySyncVersion = "HKMetadataKeySyncVersion"
