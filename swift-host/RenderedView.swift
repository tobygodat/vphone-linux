/// A view outside the screen, for `ImageRenderer`. Only apps that use one link this file.
@_spi(Resources) @MainActor public enum RenderedView {
    /// The view's own size within the proposed one, and what `rendered.py` draws it from. Its actions don't run, and it is
    /// always light, whatever the screen is. Nil if it has no size.
    public static func draw(_ view: some View, width: Double?, height: Double?) -> (width: Double, height: Double, tree: String)? {
        let tree = ViewTree(view)
        tree.use(.light)
        let offer = Scenery.offer
        Scenery.offer = (width, height)
        defer { Scenery.offer = offer }
        let nodes = tree.still
        let size = Measurer(isInSheet: false).stack(nodes, Typeface()).size(width, height)
        guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite, let json = try? Node.json(of: nodes) else { return nil }
        return (size.width, size.height, json)
    }
}
