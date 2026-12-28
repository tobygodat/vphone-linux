@_spi(Resources) import SwiftUI

public struct UIInterfaceOrientationMask: OptionSet, Sendable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let portrait = Self(rawValue: 2), portraitUpsideDown = Self(rawValue: 4)
    public static let landscapeRight = Self(rawValue: 8), landscapeLeft = Self(rawValue: 16)
    public static let landscape: Self = [.landscapeLeft, .landscapeRight]
    public static let all: Self = [.portrait, .landscape, .portraitUpsideDown], allButUpsideDown: Self = [.portrait, .landscape]
}

extension UIWindowScene {
    open class GeometryPreferences: NSObject {
        public final class iOS: GeometryPreferences {
            public var interfaceOrientations: UIInterfaceOrientationMask
            public init(interfaceOrientations: UIInterfaceOrientationMask = []) { self.interfaceOrientations = interfaceOrientations }
        }
    }

    /// The phone always stands upright.
    public func requestGeometryUpdate(_ preferences: GeometryPreferences, errorHandler: ((any Error) -> Void)? = nil) {
        guard let wanted = (preferences as? GeometryPreferences.iOS)?.interfaceOrientations, !wanted.contains(.portrait) else { return }
        SideEffects.reached("UIWindowScene.requestGeometryUpdate", "the phone stays upright")
        guard let errorHandler else { return }
        DispatchQueue.main.async { errorHandler(CocoaError(.featureUnsupported)) }
    }
}
