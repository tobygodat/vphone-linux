@_exported import Foundation

// MARK: - Values

/// Acceleration in g along the device's axes.
public struct CMAcceleration: Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var z: Double
    public init() { x = 0; y = 0; z = 0 }
    public init(x: Double, y: Double, z: Double) { self.x = x; self.y = y; self.z = z }
}

/// Rotation in radians per second about the device's axes.
public struct CMRotationRate: Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var z: Double
    public init() { x = 0; y = 0; z = 0 }
    public init(x: Double, y: Double, z: Double) { self.x = x; self.y = y; self.z = z }
}

/// A magnetic field in microteslas.
public struct CMMagneticField: Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var z: Double
    public init() { x = 0; y = 0; z = 0 }
    public init(x: Double, y: Double, z: Double) { self.x = x; self.y = y; self.z = z }
}

/// How well calibrated a magnetic field reading is.
public enum CMMagneticFieldCalibrationAccuracy: Int32, Hashable, Sendable {
    case uncalibrated = -1
    case low = 0
    case medium = 1
    case high = 2
}

/// A magnetic field with its calibration (uncalibrated here: there is no magnetometer).
public struct CMCalibratedMagneticField: Hashable, Sendable {
    public var field: CMMagneticField
    public var accuracy: CMMagneticFieldCalibrationAccuracy
    public init() { field = CMMagneticField(); accuracy = .uncalibrated }
    public init(field: CMMagneticField, accuracy: CMMagneticFieldCalibrationAccuracy) { self.field = field; self.accuracy = accuracy }
}

/// A rotation as a unit quaternion.
public struct CMQuaternion: Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var z: Double
    public var w: Double
    public init() { x = 0; y = 0; z = 0; w = 1 }
    public init(x: Double, y: Double, z: Double, w: Double) { self.x = x; self.y = y; self.z = z; self.w = w }
}

/// A rotation as a 3 × 3 matrix.
public struct CMRotationMatrix: Hashable, Sendable {
    public var m11: Double, m12: Double, m13: Double
    public var m21: Double, m22: Double, m23: Double
    public var m31: Double, m32: Double, m33: Double
    public init() { (m11, m12, m13, m21, m22, m23, m31, m32, m33) = (1, 0, 0, 0, 1, 0, 0, 0, 1) }
    public init(m11: Double, m12: Double, m13: Double, m21: Double, m22: Double, m23: Double, m31: Double, m32: Double, m33: Double) {
        (self.m11, self.m12, self.m13, self.m21, self.m22, self.m23, self.m31, self.m32, self.m33) = (m11, m12, m13, m21, m22, m23, m31, m32, m33)
    }
}

/// The reference frames an attitude can be measured against.
public struct CMAttitudeReferenceFrame: OptionSet, Hashable, Sendable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let xArbitraryZVertical = CMAttitudeReferenceFrame(rawValue: 1 << 0)
    public static let xArbitraryCorrectedZVertical = CMAttitudeReferenceFrame(rawValue: 1 << 1)
    public static let xMagneticNorthZVertical = CMAttitudeReferenceFrame(rawValue: 1 << 2)
    public static let xTrueNorthZVertical = CMAttitudeReferenceFrame(rawValue: 1 << 3)
}

// MARK: - Readings

/// A reading at a time (seconds since the device started).
open class CMLogItem: NSObject, @unchecked Sendable {
    public let timestamp: TimeInterval
    init(timestamp: TimeInterval) {
        self.timestamp = timestamp
        super.init()
    }
}

/// An accelerometer reading.
open class CMAccelerometerData: CMLogItem, @unchecked Sendable {
    public let acceleration: CMAcceleration
    init(acceleration: CMAcceleration, timestamp: TimeInterval) {
        self.acceleration = acceleration
        super.init(timestamp: timestamp)
    }
}

/// A gyroscope reading.
open class CMGyroData: CMLogItem, @unchecked Sendable {
    public let rotationRate: CMRotationRate
    init(rotationRate: CMRotationRate, timestamp: TimeInterval) {
        self.rotationRate = rotationRate
        super.init(timestamp: timestamp)
    }
}

/// A magnetometer reading.
open class CMMagnetometerData: CMLogItem, @unchecked Sendable {
    public let magneticField: CMMagneticField
    init(magneticField: CMMagneticField, timestamp: TimeInterval) {
        self.magneticField = magneticField
        super.init(timestamp: timestamp)
    }
}

/// The device's orientation: Euler angles in radians, a matrix and a quaternion.
open class CMAttitude: NSObject, @unchecked Sendable {
    public private(set) var roll: Double
    public private(set) var pitch: Double
    public private(set) var yaw: Double

    init(roll: Double, pitch: Double, yaw: Double) {
        self.roll = roll
        self.pitch = pitch
        self.yaw = yaw
        super.init()
    }

    /// The rotation from the reference frame to the device: about z by the yaw, then x by the
    /// pitch, then y by the roll.
    open var rotationMatrix: CMRotationMatrix {
        let (cz, sz) = (cos(yaw), sin(yaw)), (cx, sx) = (cos(pitch), sin(pitch)), (cy, sy) = (cos(roll), sin(roll))
        return CMRotationMatrix(m11: cz * cy - sz * sx * sy, m12: -cx * sz, m13: cy * sz * sx + cz * sy,
                                m21: cy * sz + cz * sx * sy, m22: cz * cx, m23: sz * sy - cz * cy * sx,
                                m31: -cx * sy, m32: sx, m33: cx * cy)
    }

    open var quaternion: CMQuaternion {
        let m = rotationMatrix
        let trace = m.m11 + m.m22 + m.m33
        if trace > 0 {
            let s = (trace + 1).squareRoot() * 2
            return CMQuaternion(x: (m.m32 - m.m23) / s, y: (m.m13 - m.m31) / s, z: (m.m21 - m.m12) / s, w: s / 4)
        } else if m.m11 > m.m22 && m.m11 > m.m33 {
            let s = (1 + m.m11 - m.m22 - m.m33).squareRoot() * 2
            return CMQuaternion(x: s / 4, y: (m.m12 + m.m21) / s, z: (m.m13 + m.m31) / s, w: (m.m32 - m.m23) / s)
        } else if m.m22 > m.m33 {
            let s = (1 + m.m22 - m.m11 - m.m33).squareRoot() * 2
            return CMQuaternion(x: (m.m12 + m.m21) / s, y: s / 4, z: (m.m23 + m.m32) / s, w: (m.m13 - m.m31) / s)
        } else {
            let s = (1 + m.m33 - m.m11 - m.m22).squareRoot() * 2
            return CMQuaternion(x: (m.m13 + m.m31) / s, y: (m.m23 + m.m32) / s, z: s / 4, w: (m.m21 - m.m12) / s)
        }
    }

    /// Makes this attitude relative to `attitude` (the change since then).
    open func multiply(byInverseOf attitude: CMAttitude) {
        roll -= attitude.roll
        pitch -= attitude.pitch
        yaw = Self.wrapped(yaw - attitude.yaw)
    }

    static func wrapped(_ angle: Double) -> Double {
        var a = angle.truncatingRemainder(dividingBy: 2 * .pi)
        if a > .pi { a -= 2 * .pi }
        if a < -.pi { a += 2 * .pi }
        return a
    }
}

/// The device's motion: its attitude, rotation, gravity and the person's acceleration.
open class CMDeviceMotion: CMLogItem, @unchecked Sendable {
    public let attitude: CMAttitude
    public let rotationRate: CMRotationRate
    public let gravity: CMAcceleration
    public let userAcceleration: CMAcceleration
    public let magneticField: CMCalibratedMagneticField
    /// Degrees from north, or -1 when the reference frame has no north (here always).
    public let heading: Double
    public let sensorLocation: SensorLocation

    /// Where the sensors that measured the motion are (the device itself, here).
    public enum SensorLocation: Int, Hashable, Sendable {
        case `default` = 0
        case headphoneLeft = 1
        case headphoneRight = 2
    }

    init(attitude: CMAttitude, rotationRate: CMRotationRate, gravity: CMAcceleration, userAcceleration: CMAcceleration, timestamp: TimeInterval) {
        self.attitude = attitude
        self.rotationRate = rotationRate
        self.gravity = gravity
        self.userAcceleration = userAcceleration
        magneticField = CMCalibratedMagneticField()
        heading = -1
        sensorLocation = .default
        super.init(timestamp: timestamp)
    }
}

// MARK: - Errors

/// The domain of CoreMotion's errors.
public let CMErrorDomain = "CMErrorDomain"

/// CoreMotion's error codes.
public struct CMError: RawRepresentable, Hashable, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public init(_ rawValue: UInt32) { self.rawValue = rawValue }
}

public let CMErrorNULL = CMError(100)
public let CMErrorDeviceRequiresMovement = CMError(101)
public let CMErrorTrueNorthNotAvailable = CMError(102)
public let CMErrorUnknown = CMError(103)
public let CMErrorMotionActivityNotAvailable = CMError(104)
public let CMErrorMotionActivityNotAuthorized = CMError(105)
public let CMErrorMotionActivityNotEntitled = CMError(106)
public let CMErrorInvalidParameter = CMError(107)
public let CMErrorInvalidAction = CMError(108)
public let CMErrorNotAvailable = CMError(109)
public let CMErrorNotEntitled = CMError(110)
public let CMErrorNotAuthorized = CMError(111)
public let CMErrorNilData = CMError(112)
public let CMErrorSize = CMError(113)

/// The error a sensor with nothing behind it reports.
func notAvailable(_ error: CMError = CMErrorNotAvailable) -> any Error { NSError(domain: CMErrorDomain, code: Int(error.rawValue)) }
