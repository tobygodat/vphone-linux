@_exported import Foundation

public typealias CLLocationDegrees = Double
public typealias CLLocationDistance = Double
public typealias CLLocationDirection = Double
public typealias CLLocationAccuracy = Double
public typealias CLLocationSpeed = Double
public typealias CLLocationSpeedAccuracy = Double
public typealias CLLocationDirectionAccuracy = Double

public let kCLLocationAccuracyBestForNavigation: CLLocationAccuracy = -2
public let kCLLocationAccuracyBest: CLLocationAccuracy = -1
public let kCLLocationAccuracyNearestTenMeters: CLLocationAccuracy = 10
public let kCLLocationAccuracyHundredMeters: CLLocationAccuracy = 100
public let kCLLocationAccuracyKilometer: CLLocationAccuracy = 1000
public let kCLLocationAccuracyThreeKilometers: CLLocationAccuracy = 3000
public let kCLLocationAccuracyReduced: CLLocationAccuracy = 3000
public let kCLDistanceFilterNone: CLLocationDistance = -1
public let CLLocationDistanceMax: CLLocationDistance = .greatestFiniteMagnitude
public let CLTimeIntervalMax: TimeInterval = .greatestFiniteMagnitude

/// A latitude and longitude in degrees.
public struct CLLocationCoordinate2D: Hashable, Sendable, Codable {
    public var latitude: CLLocationDegrees
    public var longitude: CLLocationDegrees
    public init() { latitude = 0; longitude = 0 }
    public init(latitude: CLLocationDegrees, longitude: CLLocationDegrees) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

public func CLLocationCoordinate2DMake(_ latitude: CLLocationDegrees, _ longitude: CLLocationDegrees) -> CLLocationCoordinate2D {
    CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
}

public func CLLocationCoordinate2DIsValid(_ coordinate: CLLocationCoordinate2D) -> Bool {
    abs(coordinate.latitude) <= 90 && abs(coordinate.longitude) <= 180
}

public let kCLLocationCoordinate2DInvalid = CLLocationCoordinate2D(latitude: -180, longitude: -180)

/// The floor of a building a location is on.
open class CLFloor: NSObject, @unchecked Sendable {
    public let level: Int
    init(level: Int) { self.level = level }
    open override func isEqual(_ object: Any?) -> Bool { (object as? CLFloor)?.level == level }
    open override var hash: Int { level.hashValue }
}

/// Whether a location came from a simulator or an accessory: here, from neither.
open class CLLocationSourceInformation: NSObject, @unchecked Sendable {
    public let isSimulatedBySoftware: Bool
    public let isProducedByAccessory: Bool
    public init(softwareSimulationState isSoftware: Bool, andExternalAccessoryState wasProcessedByAccessory: Bool) {
        isSimulatedBySoftware = isSoftware
        isProducedByAccessory = wasProcessedByAccessory
    }
    public override convenience init() { self.init(softwareSimulationState: false, andExternalAccessoryState: false) }
}

/// A location: a coordinate, its altitude and accuracies, course and speed, and when it was
/// measured. Negative accuracies, course and speed mean "not known", as on Apple platforms. Equal
/// only to itself.
open class CLLocation: NSObject, @unchecked Sendable {
    public let coordinate: CLLocationCoordinate2D
    public let altitude: CLLocationDistance
    public let ellipsoidalAltitude: CLLocationDistance
    public let horizontalAccuracy: CLLocationAccuracy
    public let verticalAccuracy: CLLocationAccuracy
    public let course: CLLocationDirection
    public let courseAccuracy: CLLocationDirectionAccuracy
    public let speed: CLLocationSpeed
    public let speedAccuracy: CLLocationSpeedAccuracy
    public let timestamp: Date
    public let floor: CLFloor?
    public let sourceInformation: CLLocationSourceInformation?

    public init(coordinate: CLLocationCoordinate2D, altitude: CLLocationDistance, horizontalAccuracy hAccuracy: CLLocationAccuracy,
                verticalAccuracy vAccuracy: CLLocationAccuracy, course: CLLocationDirection, courseAccuracy: CLLocationDirectionAccuracy,
                speed: CLLocationSpeed, speedAccuracy: CLLocationSpeedAccuracy, timestamp: Date, sourceInfo: CLLocationSourceInformation) {
        self.coordinate = coordinate
        self.altitude = altitude
        ellipsoidalAltitude = altitude
        horizontalAccuracy = hAccuracy
        verticalAccuracy = vAccuracy
        self.course = course
        self.courseAccuracy = courseAccuracy
        self.speed = speed
        self.speedAccuracy = speedAccuracy
        self.timestamp = timestamp
        floor = nil
        sourceInformation = sourceInfo
    }

    /// A location at 0, 0 with no known altitude accuracy, measured now, as `CLLocation()` is on
    /// Apple platforms (LocationProvider starts from one).
    public override convenience init() { self.init(latitude: 0, longitude: 0) }

    public convenience init(latitude: CLLocationDegrees, longitude: CLLocationDegrees) {
        self.init(coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude), altitude: 0, horizontalAccuracy: 0,
                  verticalAccuracy: -1, timestamp: Date())
    }

    public convenience init(coordinate: CLLocationCoordinate2D, altitude: CLLocationDistance, horizontalAccuracy hAccuracy: CLLocationAccuracy,
                            verticalAccuracy vAccuracy: CLLocationAccuracy, timestamp: Date) {
        self.init(coordinate: coordinate, altitude: altitude, horizontalAccuracy: hAccuracy, verticalAccuracy: vAccuracy,
                  course: -1, courseAccuracy: -1, speed: -1, speedAccuracy: -1, timestamp: timestamp)
    }

    public convenience init(coordinate: CLLocationCoordinate2D, altitude: CLLocationDistance, horizontalAccuracy hAccuracy: CLLocationAccuracy,
                            verticalAccuracy vAccuracy: CLLocationAccuracy, course: CLLocationDirection, speed: CLLocationSpeed, timestamp: Date) {
        self.init(coordinate: coordinate, altitude: altitude, horizontalAccuracy: hAccuracy, verticalAccuracy: vAccuracy,
                  course: course, courseAccuracy: -1, speed: speed, speedAccuracy: -1, timestamp: timestamp)
    }

    public convenience init(coordinate: CLLocationCoordinate2D, altitude: CLLocationDistance, horizontalAccuracy hAccuracy: CLLocationAccuracy,
                            verticalAccuracy vAccuracy: CLLocationAccuracy, course: CLLocationDirection, courseAccuracy: CLLocationDirectionAccuracy,
                            speed: CLLocationSpeed, speedAccuracy: CLLocationSpeedAccuracy, timestamp: Date) {
        self.init(coordinate: coordinate, altitude: altitude, horizontalAccuracy: hAccuracy, verticalAccuracy: vAccuracy,
                  course: course, courseAccuracy: courseAccuracy, speed: speed, speedAccuracy: speedAccuracy, timestamp: timestamp,
                  sourceInfo: CLLocationSourceInformation())
    }

    /// The distance in metres along the surface of the earth.
    public func distance(from location: CLLocation) -> CLLocationDistance {
        _distance(coordinate, location.coordinate)
    }

    /// Apple's shape: `<+lat,+lon> +/- 5.00m (speed -1.00 mps / course -1.00) @ date`.
    open override var description: String {
        "<\(_signed(coordinate.latitude, 8)),\(_signed(coordinate.longitude, 8))> +/- \(_fixed(horizontalAccuracy, 2))m "
            + "(speed \(_fixed(speed, 2)) mps / course \(_fixed(course, 2))) @ \(timestamp)"
    }
}

/// Vincenty's formula on the WGS 84 ellipsoid, which agrees with iOS to 5 cm. Points on opposite sides of the earth,
/// where it never settles, are off by up to 0.1%.
func _distance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> CLLocationDistance {
    let radius = 6_378_137.0, flat = 1 / 298.257223563
    let from = atan((1 - flat) * tan(a.latitude * .pi / 180)), to = atan((1 - flat) * tan(b.latitude * .pi / 180))
    let apart = ((b.longitude - a.longitude) * .pi / 180).remainder(dividingBy: 2 * .pi)
    var turn = apart, sine = 0.0, cosine = 1.0, angle = 0.0, slope = 0.0, middle = 0.0
    for _ in 0..<100 {
        sine = hypot(cos(to) * sin(turn), cos(from) * sin(to) - sin(from) * cos(to) * cos(turn))
        guard sine != 0 else { return a == b || cos(turn) > 0 ? 0 : .pi * radius * (1 - flat / 2) }
        cosine = sin(from) * sin(to) + cos(from) * cos(to) * cos(turn)
        angle = atan2(sine, cosine)
        let bearing = cos(from) * cos(to) * sin(turn) / sine
        slope = 1 - bearing * bearing
        middle = slope > 1e-15 ? cosine - 2 * sin(from) * sin(to) / slope : 0
        let c = flat / 16 * slope * (4 + flat * (4 - 3 * slope))
        let next = apart + (1 - c) * flat * bearing * (angle + c * sine * (middle + c * cosine * (2 * middle * middle - 1)))
        defer { turn = next }
        if abs(next - turn) < 1e-12 { break }
    }
    let polar = radius * (1 - flat), u = slope * (radius * radius - polar * polar) / (polar * polar)
    let long = 1 + u / 16384 * (4096 + u * (u * (320 - 175 * u) - 768)), short = u / 1024 * (256 + u * (u * (74 - 47 * u) - 128))
    let change = cosine * (2 * middle * middle - 1) - short / 6 * middle * (4 * sine * sine - 3) * (4 * middle * middle - 3)
    return polar * long * (angle - short * sine * (middle + short / 4 * change))
}

func _fixed(_ value: Double, _ places: Int) -> String { String(format: "%.\(places)f", value) }
func _signed(_ value: Double, _ places: Int) -> String { String(format: "%+.\(places)f", value) }
