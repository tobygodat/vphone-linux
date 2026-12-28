@_spi(Resources) import CoreGraphics
@_spi(Resources) import SwiftUI

/// The contexts of this thread. The last one is drawn in.
private final class Contexts {
    var all: [CGContext] = []
    static var current: Contexts {
        let store = Thread.current.threadDictionary
        if let known = store["vphone.contexts"] as? Contexts { return known }
        let new = Contexts()
        store["vphone.contexts"] = new
        return new
    }
}

private func reached(_ call: String, _ note: String) { onMain { SideEffects.reached(call, note) } }

public func UIGraphicsGetCurrentContext() -> CGContext? { Contexts.current.all.last }
public func UIGraphicsPushContext(_ context: CGContext) { Contexts.current.all.append(context) }
public func UIGraphicsPopContext() { _ = Contexts.current.all.popLast() }

/// A scale of 0 means the screen's.
public func UIGraphicsBeginImageContextWithOptions(_ size: CGSize, _ opaque: Bool, _ scale: CGFloat) {
    // An empty size still needs its end.
    let size = CGSize(width: max(size.width, 0.001), height: max(size.height, 0.001))
    Contexts.current.all.append(CGContext(bounds: CGRect(origin: .zero, size: size), scale: scale > 0 ? scale : 3, isOpaque: opaque)!)
}
public func UIGraphicsBeginImageContext(_ size: CGSize) { UIGraphicsBeginImageContextWithOptions(size, false, 1) }
public func UIGraphicsGetImageFromCurrentImageContext() -> UIImage? { UIGraphicsGetCurrentContext().flatMap(picture) }
public func UIGraphicsEndImageContext() { UIGraphicsPopContext() }

private func picture(_ context: CGContext) -> UIImage? {
    guard let scale = context.scale, let image = context.makeImage() else { return nil }
    return UIImage(cgImage: image, scale: scale, orientation: .up)
}

open class UIGraphicsRendererFormat: NSObject, @unchecked Sendable {
    public required override init() {}
    open class func `default`() -> Self { Self() }
    open class func preferred() -> Self { Self() }
}
open class UIGraphicsImageRendererFormat: UIGraphicsRendererFormat, @unchecked Sendable {
    public enum Range: Int, Sendable { case unspecified = -1, automatic, extended, standard }
    open var scale: CGFloat = 3
    open var opaque = false
    open var preferredRange = Range.automatic
    open var prefersExtendedRange = false
}

open class UIGraphicsImageRendererContext: NSObject {
    public let cgContext: CGContext
    public let format: UIGraphicsImageRendererFormat
    init(_ context: CGContext, _ format: UIGraphicsImageRendererFormat) { (cgContext, self.format) = (context, format) }

    open var currentImage: UIImage { picture(cgContext) ?? UIImage() }
    open func fill(_ rect: CGRect) { cgContext.fill(rect) }
    open func fill(_ rect: CGRect, blendMode: CGBlendMode) { UIRectFillUsingBlendMode(rect, blendMode, in: cgContext) }
    open func stroke(_ rect: CGRect) { cgContext.stroke(rect.insetBy(dx: 0.5, dy: 0.5), width: 1) }
    open func clip(to rect: CGRect) { cgContext.clip(to: rect) }
}

/// Makes a picture from what the app draws. See `CGContext`.
open class UIGraphicsImageRenderer: NSObject, @unchecked Sendable {
    public typealias DrawingActions = (UIGraphicsImageRendererContext) -> Void
    public let format: UIGraphicsImageRendererFormat
    private let bounds: CGRect

    public init(bounds: CGRect, format: UIGraphicsImageRendererFormat) { (self.bounds, self.format) = (bounds, format) }
    public convenience init(bounds: CGRect) { self.init(bounds: bounds, format: .default()) }
    public convenience init(size: CGSize, format: UIGraphicsImageRendererFormat) { self.init(bounds: CGRect(origin: .zero, size: size), format: format) }
    public convenience init(size: CGSize) { self.init(size: size, format: .default()) }

    open func image(actions: DrawingActions) -> UIImage {
        guard let context = CGContext(bounds: bounds, scale: format.scale, isOpaque: format.opaque) else { return UIImage() }
        UIGraphicsPushContext(context)
        defer { UIGraphicsPopContext() }
        actions(UIGraphicsImageRendererContext(context, format))
        return picture(context) ?? UIImage()
    }
    open func pngData(actions: DrawingActions) -> Data { image(actions: actions).pngData() ?? Data() }
    open func jpegData(withCompressionQuality quality: CGFloat, actions: DrawingActions) -> Data { image(actions: actions).jpegData(compressionQuality: quality) ?? Data() }
}

private func UIRectFillUsingBlendMode(_ rect: CGRect, _ mode: CGBlendMode, in context: CGContext) {
    context.saveGState()
    context.setBlendMode(mode)
    context.fill(rect)
    context.restoreGState()
}
public func UIRectFill(_ rect: CGRect) { if let context = UIGraphicsGetCurrentContext() { UIRectFillUsingBlendMode(rect, .copy, in: context) } }
public func UIRectFillUsingBlendMode(_ rect: CGRect, _ blendMode: CGBlendMode) {
    if let context = UIGraphicsGetCurrentContext() { UIRectFillUsingBlendMode(rect, blendMode, in: context) }
}
public func UIRectFrame(_ rect: CGRect) { UIGraphicsGetCurrentContext()?.stroke(rect.insetBy(dx: 0.5, dy: 0.5), width: 1) }
public func UIRectClip(_ rect: CGRect) { UIGraphicsGetCurrentContext()?.clip(to: rect) }

// Without a context these do nothing, as on Apple.
extension UIColor {
    public func setFill() { UIGraphicsGetCurrentContext()?.setFillColor(cgColor) }
    public func setStroke() { UIGraphicsGetCurrentContext()?.setStrokeColor(cgColor) }
    public func set() {
        setFill()
        setStroke()
    }
}

extension UIBezierPath {
    public func fill() { fill(with: nil, alpha: 1) }
    public func fill(with blendMode: CGBlendMode, alpha: CGFloat) { fill(with: Optional(blendMode), alpha: alpha) }
    private func fill(with blendMode: CGBlendMode?, alpha: CGFloat) {
        draw(blendMode, alpha) { $0.fillPath(using: usesEvenOddFillRule ? .evenOdd : .winding) }
    }
    public func stroke() { stroke(with: nil, alpha: 1) }
    public func stroke(with blendMode: CGBlendMode, alpha: CGFloat) { stroke(with: Optional(blendMode), alpha: alpha) }
    private func stroke(with blendMode: CGBlendMode?, alpha: CGFloat) {
        draw(blendMode, alpha) { context in
            context.setLineWidth(lineWidth)
            context.setLineCap(lineCapStyle)
            context.setLineJoin(lineJoinStyle)
            context.setMiterLimit(miterLimit)
            context.setLineDash(phase: dash.phase, lengths: dash.lengths)
            context.strokePath()
        }
    }
    public func addClip() {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        context.beginPath()
        context.addPath(cgPath)
        context.clip(using: usesEvenOddFillRule ? .evenOdd : .winding)
    }
    private func draw(_ blendMode: CGBlendMode?, _ alpha: CGFloat, _ action: (CGContext) -> Void) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        context.saveGState()
        if let blendMode {
            context.setBlendMode(blendMode)
            context.setAlpha(alpha)
        }
        context.beginPath()
        context.addPath(cgPath)
        action(context)
        context.restoreGState()
    }
}

extension UIImage {
    /// A copy whose longer side is as long as the longer side asked for, whichever that is. Nil for an empty size.
    public func preparingThumbnail(of size: CGSize) -> UIImage? {
        let full = self.size, longest = max(full.width, full.height)
        guard size.width > 0, size.height > 0, longest > 0 else { return nil }
        let factor = max(size.width, size.height) / longest
        let size = CGSize(width: full.width * factor, height: full.height * factor)
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in draw(in: CGRect(origin: .zero, size: size)) }
    }

    public func draw(in rect: CGRect) { draw(in: rect, blendMode: nil, alpha: 1) }
    public func draw(in rect: CGRect, blendMode: CGBlendMode, alpha: CGFloat) { draw(in: rect, blendMode: Optional(blendMode), alpha: alpha) }
    public func draw(at point: CGPoint) { draw(in: CGRect(origin: point, size: size)) }
    public func draw(at point: CGPoint, blendMode: CGBlendMode, alpha: CGFloat) { draw(in: CGRect(origin: point, size: size), blendMode: blendMode, alpha: alpha) }
    private func draw(in rect: CGRect, blendMode: CGBlendMode?, alpha: CGFloat) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        guard let image = cgImage else { return reached("UIImage.draw", "a symbol is left out of the drawing") }
        context.saveGState()
        if let blendMode {
            context.setBlendMode(blendMode)
            context.setAlpha(alpha)
        }
        context.drawUpright(image, in: rect)
        context.restoreGState()
    }
}

extension CALayer {
    public func render(in context: CGContext) { reached("CALayer.render", "the picture has nothing of the layer, because the host draws views later") }
}
extension UIView {
    @discardableResult public func drawHierarchy(in rect: CGRect, afterScreenUpdates afterUpdates: Bool) -> Bool {
        reached("UIView.drawHierarchy", "the picture has nothing of the view, because the host draws views later")
        return false
    }
}
