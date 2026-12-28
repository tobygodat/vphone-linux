extension Image {
    public enum ResizingMode: Hashable, Sendable { case tile, stretch }
    public enum Interpolation: Hashable, Sendable { case none, low, medium, high }

    /// Tiles and fixed edges are drawn as one stretched picture, with a message.
    public func resizable(capInsets: EdgeInsets, resizingMode: ResizingMode = .stretch) -> Image {
        if capInsets != EdgeInsets() || resizingMode == .tile {
            SideEffects.reached("Image.resizable(capInsets:resizingMode:)", "the whole picture is stretched")
        }
        return resizable()
    }
    public func resizable(resizingMode: ResizingMode) -> Image { resizable(capInsets: EdgeInsets(), resizingMode: resizingMode) }
    public func interpolation(_ interpolation: Interpolation) -> Image {
        if interpolation == .none { SideEffects.reached("Image.interpolation(.none)", "the picture is drawn smooth") }
        return self
    }
    /// Edges are always drawn smooth.
    public func antialiased(_ isAntialiased: Bool) -> Image { self }
}

extension Image {
    public enum Orientation: UInt8, CaseIterable, Hashable, Sendable {
        case up, upMirrored, down, downMirrored, left, leftMirrored, right, rightMirrored
    }
}
