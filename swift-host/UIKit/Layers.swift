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

/// The colors, corners, border and shadow behind a view.
open class CALayer: NSObject, @unchecked Sendable {
    weak var view: UIView?
    public private(set) weak var superlayer: CALayer?
    public private(set) var sublayers: [CALayer]?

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
    /// How fast time runs in the layer. The host does not follow it.
    open var speed: Float = 1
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
        var all = sublayers ?? []
        all.insert(layer, at: min(Int(index), all.count))
        sublayers = all
        changed()
    }
    open func removeFromSuperlayer() {
        superlayer?.sublayers?.removeAll { $0 === self }
        superlayer?.changed()
        superlayer = nil
    }
    open func setNeedsDisplay() { changed() }
    open func setNeedsLayout() { changed() }
    open func layoutIfNeeded() {}

    final func changed() {
        var layer = self
        while let above = layer.superlayer { layer = above }
        guard let view = layer.view else { return }
        onMain { view.changed() }
    }

    /// What a kind of layer shows by itself.
    @_spi(Resources) @MainActor open var content: Group? { nil }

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
        if opacity < 1 { shown = Group(any: shown.opacity(Double(opacity))) }
        return shown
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
