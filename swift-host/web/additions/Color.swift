import WebFoundation

extension CGColor {
    /// Every color here is sRGB.
    public func converted(to space: CGColorSpace, intent: CGColorRenderingIntent, options: Any?) -> CGColor? {
        if space.name != CGColorSpace.sRGB { _vphoneReport("CGColor.converted", "colors stay in sRGB") }
        return self
    }
}
