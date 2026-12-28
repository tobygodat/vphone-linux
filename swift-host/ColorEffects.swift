/// Changes to the colors of everything in a view, and turns in space.
extension View {
    public func colorMultiply(_ color: Color) -> some View { effect("multiply", [], ",\"\(color.rawValue)\"") }
    public func saturation(_ amount: Double) -> some View { effect("saturation", [amount]) }
    public func brightness(_ amount: Double) -> some View { effect("brightness", [amount]) }
    public func contrast(_ amount: Double) -> some View { effect("contrast", [amount]) }
    public func grayscale(_ amount: Double) -> some View { effect("saturation", [1 - amount]) }
    public func hueRotation(_ angle: Angle) -> some View { effect("hue", [angle.degrees]) }
    /// Black where the view is light, and clear where it is dark.
    public func luminanceToAlpha() -> some View { effect("luminance", []) }
    public func colorInvert() -> some View { effect("contrast", [-1]) }

    public func rotation3DEffect(
        _ angle: Angle, axis: (x: Double, y: Double, z: Double), anchor: UnitPoint = .center, anchorZ: Double = 0, perspective: Double = 1
    ) -> some View {
        effect("turn", [angle.degrees, axis.x, axis.y, axis.z, anchor.x, anchor.y, anchorZ, perspective])
    }
}
