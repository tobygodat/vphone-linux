/// A view outside the screen, for `ImageRenderer`. Only apps that use one link this file.
@_spi(Resources) @MainActor public final class RenderedView {
    private static var waiting: [RenderedView] = [], end: AnyObject?, isDrawing = false
    private let tree: ViewTree
    private var hasAppeared = false

    /// It is always light, whatever the screen is.
    public init(_ view: some View) { tree = ViewTree(view, isStill: true) }

    /// The view's own size within the proposed one, and what `rendered.py` draws it from. Nil if it has no size.
    /// What the view does when it appears runs once the current action has ended, as recorded in RendererFacts.
    public func draw(width: Double?, height: Double?) -> (width: Double, height: Double, tree: String)? {
        let (offer, isDrawing) = (Scenery.offer, Self.isDrawing)
        (Scenery.offer, Self.isDrawing) = ((width, height), true)
        defer { (Scenery.offer, Self.isDrawing) = (offer, isDrawing) }
        let nodes = tree.still
        if !hasAppeared {
            hasAppeared = true
            Self.waiting.append(self)
            if Self.end == nil { Self.end = whenActionsEnd(Self.appear) }
        }
        let size = Measurer(isInSheet: false).stack(nodes, Typeface()).size(width, height)
        guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite, let json = try? Node.json(of: nodes) else { return nil }
        return (size.width, size.height, json)
    }

    private static func appear() {
        guard !isDrawing else { return }
        while !waiting.isEmpty {
            let tree = waiting.removeFirst().tree
            tree.pass { _ in }
            _ = tree.nodes
        }
    }
}
