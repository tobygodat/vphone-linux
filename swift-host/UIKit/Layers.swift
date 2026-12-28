@_spi(Resources) import SwiftUI

public struct CACornerMask: OptionSet, Sendable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let layerMinXMinYCorner = Self(rawValue: 1), layerMaxXMinYCorner = Self(rawValue: 2)
    public static let layerMinXMaxYCorner = Self(rawValue: 4), layerMaxXMaxYCorner = Self(rawValue: 8)
    static let all = Self(rawValue: 15)
}

public struct CALayerCornerCurve: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let circular = Self(rawValue: "circular"), continuous = Self(rawValue: "continuous")
}

public struct CALayerContentsGravity: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let resize = Self(rawValue: "resize"), resizeAspect = Self(rawValue: "resizeAspect"), resizeAspectFill = Self(rawValue: "resizeAspectFill")
    public static let center = Self(rawValue: "center"), top = Self(rawValue: "top"), bottom = Self(rawValue: "bottom"), left = Self(rawValue: "left"), right = Self(rawValue: "right")
    public static let topLeft = Self(rawValue: "topLeft"), topRight = Self(rawValue: "topRight"), bottomLeft = Self(rawValue: "bottomLeft"), bottomRight = Self(rawValue: "bottomRight")
}

/// The host calls none of these.
public protocol CALayerDelegate: AnyObject {
    func display(_ layer: CALayer)
    func draw(_ layer: CALayer, in context: CGContext)
    func layerWillDraw(_ layer: CALayer)
    func layoutSublayers(of layer: CALayer)
    func action(for layer: CALayer, forKey event: String) -> (any CAAction)?
}
extension CALayerDelegate {
    public func display(_ layer: CALayer) {}
    public func draw(_ layer: CALayer, in context: CGContext) {}
    public func layerWillDraw(_ layer: CALayer) {}
    public func layoutSublayers(of layer: CALayer) {}
    public func action(for layer: CALayer, forKey event: String) -> (any CAAction)? { nil }
}

/// The colors, corners, border and shadow behind a view.
open class CALayer: NSObject, CAMediaTiming, @unchecked Sendable {
    weak var view: UIView?
    public private(set) weak var superlayer: CALayer?
    private var below: [CALayer]?
    open var sublayers: [CALayer]? {
        get { below }
        set {
            let gone = (below ?? []).filter { layer in newValue?.contains { $0 === layer } != true }
            for layer in gone { layer.superlayer = nil }
            for layer in newValue ?? [] where layer.superlayer !== self { layer.removeFromSuperlayer(); layer.superlayer = self }
            below = newValue
            changed()
        }
    }

    public required override init() {}
    public init(layer: Any) {}

    open var frame = CGRect.zero { didSet { changed() } }
    open var bounds: CGRect {
        get { CGRect(origin: .zero, size: view.map { view in MainActor.assumeIsolated { view.bounds.size } } ?? frame.size) }
        set { frame.size = newValue.size }
    }
    /// The part of the layer that is at `position`.
    open var anchorPoint = CGPoint(x: 0.5, y: 0.5) {
        didSet {
            frame.origin.x += (oldValue.x - anchorPoint.x) * frame.width
            frame.origin.y += (oldValue.y - anchorPoint.y) * frame.height
        }
    }
    open var position: CGPoint {
        get {
            if let view { return MainActor.assumeIsolated { view.center } }
            return CGPoint(x: frame.minX + anchorPoint.x * frame.width, y: frame.minY + anchorPoint.y * frame.height)
        }
        set {
            if let view { return MainActor.assumeIsolated { view.center = newValue } }
            frame.origin = CGPoint(x: newValue.x - anchorPoint.x * frame.width, y: newValue.y - anchorPoint.y * frame.height)
        }
    }
    /// The host always draws again.
    open var needsDisplayOnBoundsChange = false
    open var name: String?
    /// How time runs in the layer. The host does not follow it.
    open var speed: Float = 1, repeatCount: Float = 0
    open var beginTime: CFTimeInterval = 0, duration: CFTimeInterval = 0, timeOffset: CFTimeInterval = 0, repeatDuration: CFTimeInterval = 0
    open var autoreverses = false
    open var fillMode = CAMediaTimingFillMode.removed
    /// Around `anchorPoint`, and only what of it stays in the plane of the screen.
    open var transform = CATransform3DIdentity {
        didSet {
            turns = turns || !CATransform3DIsIdentity(transform)
            changed()
        }
    }
    /// Stays true, so that a view that turns back keeps its place in the tree and moves there.
    private var turns = false
    open func affineTransform() -> CGAffineTransform { CATransform3DGetAffineTransform(transform) }
    open func setAffineTransform(_ transform: CGAffineTransform) { self.transform = CATransform3DMakeAffineTransform(transform) }
    open var mask: CALayer? { didSet { changed() } }
    /// A `CGImage`. The host shows nothing else.
    open var contents: Any? { didSet { changed() } }
    open var contentsGravity = CALayerContentsGravity.resize { didSet { changed() } }
    open weak var delegate: (any CALayerDelegate)?
    open var actions: [String: any CAAction]?
    /// These change nothing here. Layers are drawn in the order of `sublayers`, and a shadow has the shape of the layer.
    open var zPosition: CGFloat = 0, anchorPointZ: CGFloat = 0
    open var contentsRect = CGRect(x: 0, y: 0, width: 1, height: 1), contentsCenter = CGRect(x: 0, y: 0, width: 1, height: 1)
    open var shadowPath: CGPath?
    open var sublayerTransform = CATransform3DIdentity
    open var isOpaque = false, isDoubleSided = true, isGeometryFlipped = false, drawsAsynchronously = false
    open var allowsGroupOpacity = true, allowsEdgeAntialiasing = false
    private let running = RunningAnimations()
    open func add(_ animation: CAAnimation, forKey key: String?) { running.add(animation, forKey: key, on: self) }
    open func animation(forKey key: String) -> CAAnimation? { running[key] }
    open func animationKeys() -> [String]? { running.keys }
    open func removeAnimation(forKey key: String) { running.remove(key) }
    open func removeAllAnimations() { running.removeAll() }
    open func action(forKey event: String) -> (any CAAction)? { nil }
    open class func defaultAction(forKey event: String) -> (any CAAction)? { nil }
    open class func needsDisplay(forKey key: String) -> Bool { false }
    /// What is on the screen is always the layer itself, because nothing moves.
    open func presentation() -> Self? { self }
    open func model() -> Self { self }
    open func convertTime(_ time: CFTimeInterval, from layer: CALayer?) -> CFTimeInterval { time }
    open func convertTime(_ time: CFTimeInterval, to layer: CALayer?) -> CFTimeInterval { time }
    open var backgroundColor: CGColor? { didSet { changed() } }
    open var cornerRadius: CGFloat = 0 { didSet { changed() } }
    open var cornerCurve = CALayerCornerCurve.circular { didSet { changed() } }
    open var maskedCorners = CACornerMask.all { didSet { changed() } }
    open var masksToBounds = false { didSet { changed() } }
    open var borderWidth: CGFloat = 0 { didSet { changed() } }
    open var borderColor: CGColor? = .black { didSet { changed() } }
    open var opacity: Float = 1 { didSet { changed() } }
    open var isHidden = false { didSet { changed() } }
    open var shadowColor: CGColor? = .black { didSet { changed() } }
    open var shadowOpacity: Float = 0 { didSet { changed() } }
    open var shadowRadius: CGFloat = 3 { didSet { changed() } }
    open var shadowOffset = CGSize(width: 0, height: -3) { didSet { changed() } }
    open var contentsScale: CGFloat = 1
    open var shouldRasterize = false
    open var rasterizationScale: CGFloat = 1

    open func addSublayer(_ layer: CALayer) { insertSublayer(layer, at: UInt32(sublayers?.count ?? 0)) }
    open func insertSublayer(_ layer: CALayer, at index: UInt32) {
        layer.removeFromSuperlayer()
        layer.superlayer = self
        var all = below ?? []
        all.insert(layer, at: min(Int(index), all.count))
        below = all
        changed()
    }
    open func insertSublayer(_ layer: CALayer, below sibling: CALayer?) {
        layer.removeFromSuperlayer()
        insertSublayer(layer, at: UInt32(sublayers?.firstIndex { $0 === sibling } ?? 0))
    }
    open func insertSublayer(_ layer: CALayer, above sibling: CALayer?) {
        layer.removeFromSuperlayer()
        insertSublayer(layer, at: UInt32((sublayers?.firstIndex { $0 === sibling }).map { $0 + 1 } ?? sublayers?.count ?? 0))
    }
    open func replaceSublayer(_ old: CALayer, with new: CALayer) {
        insertSublayer(new, above: old)
        old.removeFromSuperlayer()
    }
    open func removeFromSuperlayer() {
        guard let above = superlayer else { return }
        superlayer = nil
        above.below?.removeAll { $0 === self }
        if above.below?.isEmpty == true { above.below = nil }
        above.changed()
    }
    open func setNeedsDisplay() { changed() }
    open func setNeedsDisplay(_ rect: CGRect) { changed() }
    open func needsDisplay() -> Bool { false }
    open func display() {}
    open func displayIfNeeded() {}
    /// The host never asks a layer to draw or to place its sublayers.
    open func draw(in context: CGContext) {}
    open func layoutSublayers() {}
    open func setNeedsLayout() { changed() }
    open func layoutIfNeeded() {}

    open func contains(_ point: CGPoint) -> Bool { bounds.contains(point) }
    /// Where the layer is in the outermost one. Transforms don't count.
    private var origin: CGPoint {
        var (x, y, layer) = (CGFloat(0), CGFloat(0), self)
        while let above = layer.superlayer { (x, y, layer) = (x + layer.frame.minX, y + layer.frame.minY, above) }
        return CGPoint(x: x, y: y)
    }
    open func convert(_ point: CGPoint, from layer: CALayer?) -> CGPoint {
        let (there, here) = (layer?.origin ?? .zero, origin)
        return CGPoint(x: point.x + there.x - here.x, y: point.y + there.y - here.y)
    }
    open func convert(_ point: CGPoint, to layer: CALayer?) -> CGPoint {
        let (there, here) = (layer?.origin ?? .zero, origin)
        return CGPoint(x: point.x + here.x - there.x, y: point.y + here.y - there.y)
    }
    open func convert(_ rect: CGRect, from layer: CALayer?) -> CGRect { CGRect(origin: convert(rect.origin, from: layer), size: rect.size) }
    open func convert(_ rect: CGRect, to layer: CALayer?) -> CGRect { CGRect(origin: convert(rect.origin, to: layer), size: rect.size) }
    open func hitTest(_ point: CGPoint) -> CALayer? {
        let point = superlayer.map { _ in CGPoint(x: point.x - frame.minX, y: point.y - frame.minY) } ?? point
        guard !isHidden, opacity > 0, contains(point) else { return nil }
        for layer in (sublayers ?? []).reversed() { if let found = layer.hitTest(point) { return found } }
        return self
    }

    final func changed() {
        var layer = self
        while let above = layer.superlayer { layer = above }
        guard let view = layer.view else { return }
        onMain { view.changed() }
    }

    /// What a kind of layer shows by itself.
    @_spi(Resources) @MainActor open var content: Group? {
        guard let contents, let picture = contents as? CGImage else { return nil }
        let image = Image(uiImage: UIImage(cgImage: picture, scale: contentsScale, orientation: .up))
        return switch contentsGravity {
        case .resize: Group(any: image.resizable())
        case .resizeAspect: Group(any: image.resizable().scaledToFit())
        case .resizeAspectFill: Group(any: Color.clear.overlay { image.resizable().scaledToFill() })
        default: Group(any: image)
        }
    }

    /// SwiftUI's own effects move with an animation, which a matrix doesn't.
    @MainActor private func turned(_ shown: Group) -> Group {
        let t = affineTransform(), anchor = UnitPoint(x: Double(anchorPoint.x), y: Double(anchorPoint.y))
        let width = Double(t.a * t.a + t.b * t.b).squareRoot(), height = width == 0 ? Double(t.d) : Double(t.a * t.d - t.b * t.c) / width
        return Group(any: shown.scaleEffect(x: width, y: height, anchor: anchor).rotationEffect(.radians(atan2(Double(t.b), Double(t.a))), anchor: anchor)
            .offset(x: Double(t.tx), y: Double(t.ty)))
    }

    @MainActor private var outline: UnevenRoundedRectangle {
        func radius(_ corner: CACornerMask) -> Double { maskedCorners.contains(corner) ? Double(cornerRadius) : 0 }
        return UnevenRoundedRectangle(topLeadingRadius: radius(.layerMinXMinYCorner), bottomLeadingRadius: radius(.layerMinXMaxYCorner),
                                      bottomTrailingRadius: radius(.layerMaxXMaxYCorner), topTrailingRadius: radius(.layerMaxXMinYCorner))
    }

    /// Puts this layer around what its view shows. The layer's color is behind the view, even past corners it doesn't clip.
    @MainActor func dress(_ shown: Group, fill: Color?) -> Group {
        var shown = shown
        let color = fill ?? backgroundColor.map { Color(cgColor: $0) }
        for layer in (sublayers ?? []).reversed() where !layer.isHidden { shown = Group(any: shown.background { layer.placed(in: self) }) }
        if let content { shown = Group(any: shown.background { content }) }
        let hasShadow = shadowOpacity > 0 && !masksToBounds
        if let color, color != .clear {
            let back = cornerRadius > 0 ? Group(any: outline.fill(color)) : Group(any: color)
            shown = Group(any: shown.background { hasShadow ? shadowed(back) : back })
        } else if hasShadow { shown = shadowed(shown) }
        if masksToBounds { shown = cornerRadius > 0 ? Group(any: shown.clipShape(outline)) : Group(any: shown.clipped()) }
        if borderWidth > 0, let borderColor {
            shown = Group(any: shown.overlay { outline.strokeBorder(Color(cgColor: borderColor), lineWidth: Double(borderWidth)) })
        }
        if let mask { shown = Group(any: shown.mask { mask.placed(in: self) }) }
        if opacity < 1 { shown = Group(any: shown.opacity(Double(opacity))) }
        return turns ? turned(shown) : shown
    }

    /// Core Animation's radius is the blur's deviation, and SwiftUI's is twice that.
    @MainActor private func shadowed(_ shown: Group) -> Group {
        guard let shadowColor else { return shown }
        return Group(any: shown.shadow(color: Color(cgColor: shadowColor).opacity(Double(shadowOpacity)), radius: Double(shadowRadius) * 2,
                                       x: Double(shadowOffset.width), y: Double(shadowOffset.height)))
    }

    @MainActor private func placed(in parent: CALayer) -> Group {
        let shown = dress(Group(any: Color.clear), fill: nil)
        if frame == parent.bounds { return shown }
        return Group(any: shown.frame(width: Double(frame.width), height: Double(frame.height)).offset(x: Double(frame.minX), y: Double(frame.minY))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading))
    }
}

open class CAGradientLayer: CALayer, @unchecked Sendable {
    open var colors: [Any]? { didSet { changed() } }
    open var locations: [NSNumber]? { didSet { changed() } }
    open var startPoint = CGPoint(x: 0.5, y: 0) { didSet { changed() } }
    open var endPoint = CGPoint(x: 0.5, y: 1) { didSet { changed() } }

    @_spi(Resources) open override var content: Group? {
        let shades = (colors ?? []).compactMap { $0 as? CGColor }.map { Color(cgColor: $0) }
        guard shades.count > 1 else { return nil }
        let stops = shades.enumerated().map { index, color in
            Gradient.Stop(color: color, location: locations.flatMap { index < $0.count ? $0[index].doubleValue : nil } ?? Double(index) / Double(shades.count - 1))
        }
        func point(_ point: CGPoint) -> UnitPoint { UnitPoint(x: Double(point.x), y: Double(point.y)) }
        return Group(any: LinearGradient(stops: stops, startPoint: point(startPoint), endPoint: point(endPoint)))
    }
}
