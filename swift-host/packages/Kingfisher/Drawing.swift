@_spi(Resources) import CoreGraphics
import UIKit
@_spi(Resources) import SwiftUI

// In place of Kingfisher's ImageDrawing.swift, Filter.swift and GraphicsContext.swift. The host can give a picture another
// size, but it cannot change pixels. What needs that says so and leaves the picture as it was.
func unchanged(_ image: UIImage, _ call: String) -> UIImage {
    let note = "the picture is shown unchanged, because the host can't edit pictures"
    if Thread.isMainThread { MainActor.assumeIsolated { SideEffects.reached("Kingfisher \(call)", note) } }
    else { Task { @MainActor in SideEffects.reached("Kingfisher \(call)", note) } }
    return image
}

extension KingfisherWrapper where Base: KFCrossPlatformImage {
    public func image(withBlendMode blendMode: CGBlendMode, alpha: CGFloat = 1.0, backgroundColor: KFCrossPlatformColor? = nil) -> KFCrossPlatformImage {
        unchanged(base, "blend mode")
    }
    public func image(withRoundRadius radius: CGFloat, fit size: CGSize, roundingCorners corners: RectCorner = .all,
                      backgroundColor: KFCrossPlatformColor? = nil) -> KFCrossPlatformImage {
        unchanged(resize(to: size), "round corners")
    }

    func resize(to size: CGSize, for contentMode: UIView.ContentMode) -> KFCrossPlatformImage {
        switch contentMode {
        case .scaleAspectFit: resize(to: size, for: .aspectFit)
        case .scaleAspectFill: resize(to: size, for: .aspectFill)
        default: resize(to: size)
        }
    }
    public func resize(to size: CGSize) -> KFCrossPlatformImage {
        guard let image = base.cgImage, size.width > 0, size.height > 0 else { return base }
        let isUpright = ![.left, .right, .leftMirrored, .rightMirrored].contains(base.imageOrientation)
        let (width, height) = (Int((size.width * base.scale).rounded()), Int((size.height * base.scale).rounded()))
        let resized = CGImage(data: image.data, width: isUpright ? width : height, height: isUpright ? height : width)
        return UIImage(cgImage: resized, scale: base.scale, orientation: base.imageOrientation)
    }
    public func resize(to targetSize: CGSize, for contentMode: ContentMode) -> KFCrossPlatformImage {
        resize(to: size.kf.resize(to: targetSize, for: contentMode))
    }
    public func scaled(to scale: CGFloat) -> KFCrossPlatformImage {
        guard scale != self.scale, let cgImage else { return base }
        return KingfisherWrapper.image(cgImage: cgImage, scale: scale, refImage: base)
    }
    public func crop(to size: CGSize, anchorOn anchor: CGPoint) -> KFCrossPlatformImage { unchanged(base, "crop") }
    public func blurred(withRadius radius: CGFloat) -> KFCrossPlatformImage { unchanged(base, "blur") }
    public func overlaying(with color: KFCrossPlatformColor, fraction: CGFloat) -> KFCrossPlatformImage { unchanged(base, "overlay") }
    public func tinted(with color: KFCrossPlatformColor) -> KFCrossPlatformImage { unchanged(base, "tint") }
    public func adjusted(brightness: CGFloat, contrast: CGFloat, saturation: CGFloat, inputEV: CGFloat) -> KFCrossPlatformImage {
        unchanged(base, "color control")
    }

    /// Nothing is decoded ahead of time here, so the picture is ready as it is.
    public var decoded: KFCrossPlatformImage { base }
    public func decoded(scale: CGFloat) -> KFCrossPlatformImage { scaled(to: scale) }
}

func autoreleasepool<Result>(invoking body: () throws -> Result) rethrows -> Result { try body() }

/// Foundation on Linux has no NSCache contents that it can discard.
protocol NSDiscardableContent: AnyObject {
    func beginContentAccess() -> Bool
    func endContentAccess()
    func discardContentIfPossible()
    func isContentDiscarded() -> Bool
}

/// Shows a still picture. UIImage refuses animated ones with a message.
open class AnimatedImageView: UIImageView {}

/// Holds a picture for text. The host's text has no attachments, so nothing shows it.
open class NSTextAttachment: NSObject {
    open var image: UIImage?
    open var bounds = CGRect.zero
}

extension URLError {
    enum NetworkUnavailableReason { case cellular, expensive, constrained }
    /// Low Data Mode is never on here.
    var networkUnavailableReason: NetworkUnavailableReason? { nil }
}

extension URLRequest {
    var allowsConstrainedNetworkAccess: Bool { get { true } set {} }
}

extension UIImage {
    /// The host's screens run left to right.
    func imageFlippedForRightToLeftLayoutDirection() -> UIImage { self }
    func withAlignmentRectInsets(_ insets: UIEdgeInsets) -> UIImage { unchanged(self, "alignment insets") }
}

// The host makes no real connection, so no server's certificate is ever asked about.
final class SecTrust {}
let _vphoneServerTrustMethod = "NSURLAuthenticationMethodServerTrust"
extension URLProtectionSpace { var _vphoneServerTrust: SecTrust? { nil } }
extension URLCredential { convenience init(trust: SecTrust) { self.init(user: "", password: "", persistence: .none) } }

/// A network that is always there. An answer, or its absence, comes from the --responses file.
struct NWPath: Sendable {
    enum Status { case satisfied, unsatisfied, requiresConnection }
    let status = Status.satisfied
}
final class NWPathMonitor: @unchecked Sendable {
    let currentPath = NWPath()
    var pathUpdateHandler: (@Sendable (NWPath) -> Void)?
    func start(queue: DispatchQueue) { queue.async { [self] in pathUpdateHandler?(currentPath) } }
    func cancel() { pathUpdateHandler = nil }
}
