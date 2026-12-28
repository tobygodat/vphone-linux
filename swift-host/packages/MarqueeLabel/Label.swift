@_exported import UIKit
@_spi(Resources) import SwiftUI

/// The host draws no Core Animation, so a text that is too long is cut off instead of moving.
open class MarqueeLabel: UILabel {
    public enum MarqueeType { case left, leftRight, right, rightLeft, continuous, continuousReverse }
    public enum SpeedLimit { case rate(CGFloat), duration(CGFloat) }

    open var type = MarqueeType.continuous {
        didSet { SideEffects.reached("MarqueeLabel", "its text stands still, because the host has no Core Animation") }
    }
    open var speed = SpeedLimit.duration(7)
    open var animationDelay: CGFloat = 1
    open var fadeLength: CGFloat = 0
    open var leadingBuffer: CGFloat = 0
    open var trailingBuffer: CGFloat = 0
}
