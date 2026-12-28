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
open class AnimatedImageView: UIImageView {
    public var purgeFramesOnBackground = false
}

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

/// Values attached to objects, in place of the Objective-C runtime's. An entry goes once its object is gone.
private final class Attached: @unchecked Sendable {
    struct Key: Hashable { let object: ObjectIdentifier, name: UnsafeRawPointer }
    struct Entry { weak var object: AnyObject?; let value: Any }
    static let shared = Attached()
    private let lock = NSRecursiveLock()
    private var entries: [Key: Entry] = [:]
    private var limit = 256

    func get(_ object: AnyObject, _ name: UnsafeRawPointer) -> Any? {
        lock.withLock {
            guard let entry = entries[Key(object: ObjectIdentifier(object), name: name)], entry.object === object else { return nil }
            return entry.value
        }
    }
    func set(_ object: AnyObject, _ name: UnsafeRawPointer, _ value: Any?) {
        // What is dropped is released after the lock, because its deinit may come back here.
        let dropped = lock.withLock { () -> [Any] in
            let key = Key(object: ObjectIdentifier(object), name: name)
            var dropped: [Any] = entries[key].map { [$0] } ?? []
            entries[key] = value.map { Entry(object: object, value: $0) }
            if entries.count > limit {
                dropped += entries.values.filter { $0.object == nil }
                entries = entries.filter { $0.value.object != nil }
                limit = max(256, entries.count * 2)
            }
            return dropped
        }
        _ = dropped
    }
}

func getAssociatedObject<T>(_ object: Any, _ key: UnsafeRawPointer) -> T? { Attached.shared.get(object as AnyObject, key) as? T }
func setRetainedAssociatedObject<T>(_ object: Any, _ key: UnsafeRawPointer, _ value: T) {
    let shown = Mirror(reflecting: value)
    Attached.shared.set(object as AnyObject, key, shown.displayStyle == .optional ? shown.children.first?.value : value)
}
