@_spi(Resources) import SwiftUI

public struct CAShapeLayerFillRule: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let nonZero = Self(rawValue: "non-zero"), evenOdd = Self(rawValue: "even-odd")
}
public struct CAShapeLayerLineCap: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let butt = Self(rawValue: "butt"), round = Self(rawValue: "round"), square = Self(rawValue: "square")
}
public struct CAShapeLayerLineJoin: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let miter = Self(rawValue: "miter"), round = Self(rawValue: "round"), bevel = Self(rawValue: "bevel")
}

open class CAShapeLayer: CALayer, @unchecked Sendable {
    open var path: CGPath? { didSet { changed() } }
    open var fillColor: CGColor? = .black { didSet { changed() } }
    open var fillRule = CAShapeLayerFillRule.nonZero { didSet { changed() } }
    open var strokeColor: CGColor? { didSet { changed() } }
    open var strokeStart: CGFloat = 0 { didSet { changed() } }
    open var strokeEnd: CGFloat = 1 { didSet { changed() } }
    open var lineWidth: CGFloat = 1 { didSet { changed() } }
    open var miterLimit: CGFloat = 10 { didSet { changed() } }
    open var lineCap = CAShapeLayerLineCap.butt { didSet { changed() } }
    open var lineJoin = CAShapeLayerLineJoin.miter { didSet { changed() } }
    open var lineDashPhase: CGFloat = 0 { didSet { changed() } }
    open var lineDashPattern: [NSNumber]? { didSet { changed() } }

    @_spi(Resources) open override var content: Group? {
        guard let path else { return super.content }
        var shown = Group(any: Color.clear)
        if let fillColor { shown = Group(any: shown.overlay { Path(path).fill(Color(cgColor: fillColor), style: FillStyle(eoFill: fillRule == .evenOdd)) }) }
        if let strokeColor, lineWidth > 0, strokeEnd > strokeStart {
            let style = StrokeStyle(lineWidth: Double(lineWidth), lineCap: .init(rawValue: lineCap.rawValue) ?? .butt, lineJoin: .init(rawValue: lineJoin.rawValue) ?? .miter,
                                    miterLimit: Double(miterLimit), dash: (lineDashPattern ?? []).map(\.doubleValue), dashPhase: Double(lineDashPhase))
            shown = Group(any: shown.overlay { Path(path).trim(from: Double(strokeStart), to: Double(strokeEnd)).stroke(Color(cgColor: strokeColor), style: style) })
        }
        return shown
    }
}
