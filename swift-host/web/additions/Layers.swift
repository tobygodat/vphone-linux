import WebFoundation

/// What a layer does when one of its properties changes.
public protocol CAAction {}
extension CAAnimation: CAAction {}
extension NSNull: CAAction {}

public typealias CAShapeLayerLineCap = CGLineCap
public typealias CAShapeLayerLineJoin = CGLineJoin

extension CALayer {
    /// Core Animation sees every change of a property its class animates. Here the property's observer calls this.
    public func _vphoneChanged(_ key: String, from old: CGFloat, to new: CGFloat) {
        _vphoneValues[key] = new
        setNeedsDisplay()
        guard old != new, isCommitted, !CATransaction.disableActions(), let animation = action(forKey: key) as? CABasicAnimation else { return }
        animation.fromValue = animation.fromValue ?? old
        add(animation, forKey: key)
    }

    /// The value a running animation gives such a property now.
    public func _vphonePresented(_ key: String) -> CGFloat? {
        guard _vphoneAnimates(key) else { return nil }
        return CGFloat(presented(.custom(key), model: modelValue(.custom(key))).scalar)
    }

    func _vphoneAnimates(_ key: String? = nil) -> Bool {
        animatingGroups.contains { group in
            group.entries.contains { entry in
                guard entry.layer === self, case .custom(let name) = entry.property else { return false }
                return key == nil || key == name
            }
        }
    }

    /// A plain layer with the values that show now.
    func _vphonePresentation() -> CALayer {
        let shown = CALayer(layer: self)
        shown.position = presented(.position, model: .point(position)).point
        shown.bounds = presented(.bounds, model: .rect(bounds)).rect
        shown.opacity = Float(presented(.opacity, model: .scalar(Double(opacity))).scalar)
        shown.cornerRadius = CGFloat(presented(.cornerRadius, model: .scalar(Double(cornerRadius))).scalar)
        shown.transform = CATransform3D(affine: presented(.transform, model: .transform(transform.affine)).transform)
        return shown
    }

    func _vphoneRecord() {
        let recorder = UIGraphicsRecordingContext(origin: .zero, scale: contentsScale)
        draw(in: recorder)
        recorder.finish()
        _vphoneDrawing = recorder.commands
    }

    /// A layer's drawing never leaves its bounds.
    func _vphonePaint(into list: inout DisplayList, context: PaintContext, in rect: CGRect) {
        if isGeometryFlipped, sublayers?.isEmpty == false { _vphoneReport("CALayer.isGeometryFlipped", "sublayers keep their places") }
        guard !_vphoneDrawing.isEmpty else { return }
        list.append(.save)
        list.append(.clipRect(rect))
        for command in UIView.DrawingCache.translated(_vphoneDrawing, by: context.origin) { list.append(command) }
        list.append(.restore)
    }
}

extension LayerKeyPath {
    init?(custom key: String, of layer: CALayer) {
        guard type(of: layer).needsDisplay(forKey: key) else { return nil }
        property = .custom(key)
        component = .whole
    }
}

extension CAAnimation {
    public func copy() -> Any {
        guard type(of: self) == CABasicAnimation.self, let from = self as? CABasicAnimation else {
            fatalError("vphone: \(type(of: self)) can't be copied")
        }
        let copy = CABasicAnimation(keyPath: from.keyPath)
        copy.fromValue = from.fromValue; copy.toValue = from.toValue; copy.byValue = from.byValue
        copy.isAdditive = from.isAdditive; copy.isCumulative = from.isCumulative
        copy.duration = duration; copy.beginTime = beginTime; copy.timingFunction = timingFunction
        copy.isRemovedOnCompletion = isRemovedOnCompletion; copy.fillMode = fillMode; copy.repeatCount = repeatCount
        copy.repeatDuration = repeatDuration; copy.autoreverses = autoreverses; copy.speed = speed; copy.timeOffset = timeOffset
        copy.delegate = delegate
        return copy
    }
}

extension UIGraphicsRecordingContext {
    /// Limits what follows to where a gradient is opaque.
    @preconcurrency @MainActor public func _vphoneClip(in bounds: CGRect, to paint: (UIGraphicsRecordingContext) -> Void) {
        let recorder = UIGraphicsRecordingContext(origin: .zero, scale: 1)
        paint(recorder)
        recorder.finish()
        clip(toMask: recorder.commands, bounds: bounds)
    }
}

extension CATransform3D {
    public init(m11: CGFloat, m12: CGFloat, m13: CGFloat, m14: CGFloat, m21: CGFloat, m22: CGFloat, m23: CGFloat, m24: CGFloat,
                m31: CGFloat, m32: CGFloat, m33: CGFloat, m34: CGFloat, m41: CGFloat, m42: CGFloat, m43: CGFloat, m44: CGFloat) {
        self.init()
        (self.m11, self.m12, self.m13, self.m14) = (m11, m12, m13, m14)
        (self.m21, self.m22, self.m23, self.m24) = (m21, m22, m23, m24)
        (self.m31, self.m32, self.m33, self.m34) = (m31, m32, m33, m34)
        (self.m41, self.m42, self.m43, self.m44) = (m41, m42, m43, m44)
    }
}

extension CGPoint {
    public func equalTo(_ other: CGPoint) -> Bool { self == other }
}
