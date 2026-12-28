@_spi(Resources) import SwiftUI
@_spi(Resources) import UIKit

public struct AVLayerVideoGravity: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let resizeAspect = Self(rawValue: "AVLayerVideoGravityResizeAspect"), resizeAspectFill = Self(rawValue: "AVLayerVideoGravityResizeAspectFill")
    public static let resize = Self(rawValue: "AVLayerVideoGravityResize")
}

/// Black where the film would be.
open class AVPlayerLayer: CALayer, @unchecked Sendable {
    open var player: AVPlayer? { didSet { setNeedsDisplay() } }
    open var videoGravity = AVLayerVideoGravity.resizeAspect
    open var isReadyForDisplay: Bool { false }
    public convenience init(player: AVPlayer?) {
        self.init()
        self.player = player
    }
    @_spi(Resources) open override var content: Group? { player == nil ? nil : Group(any: Color.black) }
}
