import FoundationEssentials
import struct Foundation.CGSize

/// Builds a view that needs the sizes of others before it can place them, such as a chart with labels beside its plot.
/// Only apps that have one link this file.
@_spi(Resources) public struct Measured: View {
    public let body: Group

    public init(_ content: @escaping @MainActor (Sizes) -> Group) {
        body = Group { tree in
            let sizes = Sizes(tree)
            return tree.render(content(sizes), at: .position(-1))
        }
    }
}

@_spi(Resources) @MainActor public final class Sizes {
    /// A view that is already built, so that measuring and showing it is the same view.
    @MainActor public struct Piece {
        public let view: Group
        fileprivate let sized: Sized

        public func size(width: Double? = nil, height: Double? = nil) -> CGSize {
            let size = sized.size(width, height)
            return CGSize(width: size.width, height: size.height)
        }
    }

    private let tree: ViewTree
    private let measurer = Measurer(isInSheet: false)
    private var count = 0

    fileprivate init(_ tree: ViewTree) { self.tree = tree }

    /// Call this in the same order each time, because the views keep their state by it.
    public func piece(_ view: Group) -> Piece {
        count += 1
        let nodes = tree.render(view, at: .position(count - 1))
        return Piece(view: Group(nodes), sized: measurer.stack(nodes, Typeface()))
    }
}

extension View {
    /// Drawn, but no part of what checks find, like what an app hides from accessibility.
    @_spi(Resources) public func unlisted() -> Group { modify { $0.isHidden = true } }
}
