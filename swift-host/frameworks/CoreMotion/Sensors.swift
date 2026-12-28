@_exported import Foundation
@_spi(Resources) import SwiftUI

public typealias CMAccelerometerHandler = (CMAccelerometerData?, (any Error)?) -> Void
public typealias CMGyroHandler = (CMGyroData?, (any Error)?) -> Void
public typealias CMDeviceMotionHandler = (CMDeviceMotion?, (any Error)?) -> Void
public typealias CMMagnetometerHandler = (CMMagnetometerData?, (any Error)?) -> Void

/// Whether the app may read motion and fitness data.
public enum CMAuthorizationStatus: Int, Hashable, Sendable { case notDetermined = 0, restricted, denied, authorized }

/// The motion sensors of a device that has none, as in Apple's simulator: every one is unavailable and no reading comes.
open class CMMotionManager: NSObject, @unchecked Sendable {
    open var accelerometerUpdateInterval: TimeInterval = 0.01
    open var gyroUpdateInterval: TimeInterval = 0.01
    open var magnetometerUpdateInterval: TimeInterval = 0.01
    open var deviceMotionUpdateInterval: TimeInterval = 0.01
    open var showsDeviceMovementDisplay = false

    open var accelerometerData: CMAccelerometerData? { nil }
    open var gyroData: CMGyroData? { nil }
    open var magnetometerData: CMMagnetometerData? { nil }
    open var deviceMotion: CMDeviceMotion? { nil }
    open var attitudeReferenceFrame: CMAttitudeReferenceFrame { .xArbitraryZVertical }

    public override init() { super.init() }

    open var isAccelerometerAvailable: Bool { false }
    open var isGyroAvailable: Bool { false }
    open var isDeviceMotionAvailable: Bool { false }
    open var isMagnetometerAvailable: Bool { false }
    open var isAccelerometerActive: Bool { false }
    open var isGyroActive: Bool { false }
    open var isDeviceMotionActive: Bool { false }
    open var isMagnetometerActive: Bool { false }
    open class func availableAttitudeReferenceFrames() -> CMAttitudeReferenceFrame { [] }

    open func startAccelerometerUpdates() { reached() }
    open func startAccelerometerUpdates(to queue: OperationQueue, withHandler handler: @escaping CMAccelerometerHandler) { reached() }
    open func stopAccelerometerUpdates() {}
    open func startGyroUpdates() { reached() }
    open func startGyroUpdates(to queue: OperationQueue, withHandler handler: @escaping CMGyroHandler) { reached() }
    open func stopGyroUpdates() {}
    open func startMagnetometerUpdates() { reached() }
    open func startMagnetometerUpdates(to queue: OperationQueue, withHandler handler: @escaping CMMagnetometerHandler) { reached() }
    open func stopMagnetometerUpdates() {}
    open func startDeviceMotionUpdates() { reached() }
    open func startDeviceMotionUpdates(to queue: OperationQueue, withHandler handler: @escaping CMDeviceMotionHandler) { reached() }
    open func startDeviceMotionUpdates(using referenceFrame: CMAttitudeReferenceFrame) { reached() }
    open func startDeviceMotionUpdates(using referenceFrame: CMAttitudeReferenceFrame, to queue: OperationQueue,
                                       withHandler handler: @escaping CMDeviceMotionHandler) { reached() }
    open func stopDeviceMotionUpdates() {}
}

private func reached() {
    let (call, note) = ("CoreMotion", "there are no motion sensors, so no reading comes")
    if Thread.isMainThread { MainActor.assumeIsolated { SideEffects.reached(call, note) } } else {
        DispatchQueue.main.async { SideEffects.reached(call, note) }
    }
}
private func refuse<Value>(_ queue: OperationQueue, _ handler: @escaping (Value?, (any Error)?) -> Void, _ error: CMError = CMErrorNotAvailable) {
    nonisolated(unsafe) let handler = handler
    queue.addOperation { handler(nil, notAvailable(error)) }
}

open class CMAltimeter: NSObject, @unchecked Sendable {
    public override init() { super.init() }
    open class func isRelativeAltitudeAvailable() -> Bool { false }
    open class func isAbsoluteAltitudeAvailable() -> Bool { false }
    open class func authorizationStatus() -> CMAuthorizationStatus { .restricted }
    open func startRelativeAltitudeUpdates(to queue: OperationQueue, withHandler handler: @escaping (CMAltitudeData?, (any Error)?) -> Void) {
        reached()
        refuse(queue, handler)
    }
    open func stopRelativeAltitudeUpdates() {}
}

/// A change in altitude and the air pressure.
open class CMAltitudeData: CMLogItem, @unchecked Sendable {
    public let relativeAltitude: NSNumber
    public let pressure: NSNumber
    init(relativeAltitude: Double, pressure: Double, timestamp: TimeInterval) {
        self.relativeAltitude = NSNumber(value: relativeAltitude)
        self.pressure = NSNumber(value: pressure)
        super.init(timestamp: timestamp)
    }
}

/// Steps and distance walked: none here.
open class CMPedometer: NSObject, @unchecked Sendable {
    public override init() { super.init() }
    open class func isStepCountingAvailable() -> Bool { false }
    open class func isDistanceAvailable() -> Bool { false }
    open class func isFloorCountingAvailable() -> Bool { false }
    open class func isPaceAvailable() -> Bool { false }
    open class func isCadenceAvailable() -> Bool { false }
    open class func authorizationStatus() -> CMAuthorizationStatus { .restricted }
    open func queryPedometerData(from start: Date, to end: Date, withHandler handler: @escaping (CMPedometerData?, (any Error)?) -> Void) {
        reached()
        handler(nil, notAvailable())
    }
    open func startUpdates(from start: Date, withHandler handler: @escaping (CMPedometerData?, (any Error)?) -> Void) {
        reached()
        handler(nil, notAvailable())
    }
    open func stopUpdates() {}
    /// Whether the pedometer reports when walking pauses and resumes.
    open class func isPedometerEventTrackingAvailable() -> Bool { false }
    open func startEventUpdates(handler: @escaping CMPedometerEventHandler) {
        reached()
        handler(nil, notAvailable())
    }
    open func stopEventUpdates() {}
}

public typealias CMPedometerHandler = (CMPedometerData?, (any Error)?) -> Void
public typealias CMPedometerEventHandler = (CMPedometerEvent?, (any Error)?) -> Void

/// Steps and distance over a period.
open class CMPedometerData: NSObject, @unchecked Sendable {
    public let startDate: Date
    public let endDate: Date
    public let numberOfSteps: NSNumber
    public let distance: NSNumber?
    public let floorsAscended: NSNumber? = nil
    public let floorsDescended: NSNumber? = nil
    /// Seconds per metre.
    public let currentPace: NSNumber? = nil
    /// Steps per second.
    public let currentCadence: NSNumber? = nil
    public let averageActivePace: NSNumber? = nil
    init(startDate: Date, endDate: Date, numberOfSteps: Int, distance: Double?) {
        self.startDate = startDate
        self.endDate = endDate
        self.numberOfSteps = NSNumber(value: numberOfSteps)
        self.distance = distance.map { NSNumber(value: $0) }
        super.init()
    }
}

/// Whether walking paused or resumed.
public enum CMPedometerEventType: Int, Hashable, Sendable {
    case pause = 0
    case resume = 1
}

/// A pause or resumption of walking.
open class CMPedometerEvent: NSObject, @unchecked Sendable {
    public let date: Date
    public let type: CMPedometerEventType
    init(date: Date, type: CMPedometerEventType) {
        self.date = date
        self.type = type
        super.init()
    }
}

/// Walking, running, driving: none here.
open class CMMotionActivityManager: NSObject, @unchecked Sendable {
    public override init() { super.init() }
    open class func isActivityAvailable() -> Bool { false }
    open class func authorizationStatus() -> CMAuthorizationStatus { .restricted }
    open func startActivityUpdates(to queue: OperationQueue, withHandler handler: @escaping (CMMotionActivity?) -> Void) { reached() }
    open func stopActivityUpdates() {}
    open func queryActivityStarting(from start: Date, to end: Date, to queue: OperationQueue,
                                    withHandler handler: @escaping ([CMMotionActivity]?, (any Error)?) -> Void) {
        refuse(queue, handler, CMErrorMotionActivityNotAvailable)
    }
}

/// What the person was doing.
open class CMMotionActivity: CMLogItem, @unchecked Sendable {
    public enum Confidence: Int, Hashable, Sendable { case low = 0, medium, high }
    public let confidence: Confidence = .low
    public let startDate = Date()
    public let unknown = true
    public let stationary = false
    public let walking = false
    public let running = false
    public let automotive = false
    public let cycling = false
}

public typealias CMMotionActivityConfidence = CMMotionActivity.Confidence
