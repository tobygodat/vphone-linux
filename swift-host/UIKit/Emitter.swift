@_spi(Resources) import SwiftUI

public struct CAEmitterLayerEmitterShape: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let point = Self(rawValue: "point"), line = Self(rawValue: "line"), rectangle = Self(rawValue: "rectangle")
    public static let cuboid = Self(rawValue: "cuboid"), circle = Self(rawValue: "circle"), sphere = Self(rawValue: "sphere")
}
public struct CAEmitterLayerEmitterMode: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let points = Self(rawValue: "points"), outline = Self(rawValue: "outline"), surface = Self(rawValue: "surface"), volume = Self(rawValue: "volume")
}
public struct CAEmitterLayerRenderMode: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let unordered = Self(rawValue: "unordered"), oldestFirst = Self(rawValue: "oldestFirst"), oldestLast = Self(rawValue: "oldestLast")
    public static let backToFront = Self(rawValue: "backToFront"), additive = Self(rawValue: "additive")
}

/// Keeps what an app puts in it.
open class CAEmitterCell: NSObject, @unchecked Sendable {
    open var name: String?
    open var isEnabled = true
    open var contents: Any?
    open var contentsRect = CGRect(x: 0, y: 0, width: 1, height: 1)
    open var contentsScale: CGFloat = 1
    open var birthRate: Float = 0
    open var lifetime: Float = 0, lifetimeRange: Float = 0
    open var velocity: CGFloat = 0, velocityRange: CGFloat = 0
    open var xAcceleration: CGFloat = 0, yAcceleration: CGFloat = 0, zAcceleration: CGFloat = 0
    open var emissionLatitude: CGFloat = 0, emissionLongitude: CGFloat = 0, emissionRange: CGFloat = 0
    open var scale: CGFloat = 1, scaleRange: CGFloat = 0, scaleSpeed: CGFloat = 0
    open var spin: CGFloat = 0, spinRange: CGFloat = 0
    open var color: CGColor? = .white
    open var redRange: Float = 0, greenRange: Float = 0, blueRange: Float = 0, alphaRange: Float = 0
    open var redSpeed: Float = 0, greenSpeed: Float = 0, blueSpeed: Float = 0, alphaSpeed: Float = 0
    open var beginTime: Double = 0, duration: Double = .infinity
    open var emitterCells: [CAEmitterCell]?
}

/// Shows no particles.
open class CAEmitterLayer: CALayer, @unchecked Sendable {
    open var emitterCells: [CAEmitterCell]? {
        didSet {
            if emitterCells?.isEmpty == false { onMain { SideEffects.reached("CAEmitterLayer", "no particles are shown") } }
        }
    }
    open var birthRate: Float = 1
    open var lifetime: Float = 1
    open var emitterPosition = CGPoint.zero
    open var emitterZPosition: CGFloat = 0
    open var emitterSize = CGSize.zero
    open var emitterDepth: CGFloat = 0
    open var emitterShape = CAEmitterLayerEmitterShape.point
    open var emitterMode = CAEmitterLayerEmitterMode.volume
    open var renderMode = CAEmitterLayerRenderMode.unordered
    open var preservesDepth = false
    open var velocity: Float = 1
    open var scale: Float = 1
    open var spin: Float = 1
    open var seed: UInt32 = 0
}
