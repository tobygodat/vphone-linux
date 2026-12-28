extension View {
    /// Gives each `ContainerRelativeShape` inside the corners of this shape, less its distance to the nearest edge of
    /// this view. A shape of the app's own counts as a rectangle.
    public func containerShape(_ shape: some InsettableShape) -> some View {
        let look = shape._look
        return effect("container", [], look.own == nil ? look.outline.json() : ",{\"shape\":\"rectangle\"}")
    }
}
