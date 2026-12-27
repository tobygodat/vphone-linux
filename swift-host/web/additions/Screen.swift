// SwiftUI stacks the views of a screen that has several and no container: a window's, a sheet's or a navigation screen's.
import WebFoundation

package struct _VphoneScreen<Content: View>: View {
    let content: Content
    package typealias Body = Never
    package static func _makeNode(_ context: _NodeContext<Self>) -> TypedNode<Self> { _VphoneScreenNode(context) }
}

@MainActor package func _vphoneScreen(_ view: AnyView) -> AnyView { AnyView(_VphoneScreen(content: view)) }

/// Takes part in layout only while it has more than one view to stack.
@MainActor
package final class _VphoneScreenNode<Content: View>: TypedNode<_VphoneScreen<Content>> {
    package private(set) var child: TypedNode<Content>!
    private let stack = VStackLayout()

    init(_ context: _NodeContext<_VphoneScreen<Content>>) {
        super.init(view: context.view, parent: context.parent, runtime: context.runtime, environment: context.environment)
        child = Content._makeNode(_NodeContext(view: context.view.content, parent: self, environment: context.environment))
    }

    override package func update(view: _VphoneScreen<Content>, environment: EnvironmentValues, force: Bool) {
        self.view = view
        self.environment = environment
        clearNeedsUpdate()
        child.update(view: view.content, environment: environment, force: force)
    }

    private var subviews: LayoutSubviews {
        let nodes = child.layoutChildren
        for node in nodes { node.stackOrientation = .vertical }
        return LayoutSubviews(nodes.enumerated().map { LayoutSubview(node: $1, container: self, index: $0) })
    }

    override package var isLayoutNode: Bool { child.layoutChildren.count > 1 }
    override package var layoutChildren: [ViewNode] {
        let nodes = child.layoutChildren
        return nodes.count > 1 ? [self] : nodes
    }
    override package var paintedChildren: [ViewNode] { child.layoutChildren }
    override package var structuralChildren: [ViewNode] { [child] }
    override package var layoutSpacing: ViewSpacing {
        var cache: Void = ()
        return stack.spacing(subviews: subviews, cache: &cache)
    }
    override package var nodeDescription: String { "Screen" }

    override package func computeSizeThatFits(_ proposal: ProposedViewSize) -> CGSize {
        var cache: Void = ()
        return stack.sizeThatFits(proposal: proposal, subviews: subviews, cache: &cache)
    }

    override package func layoutContents(proposal: ProposedViewSize) {
        var cache: Void = ()
        stack.placeSubviews(in: CGRect(origin: .zero, size: frame.size), proposal: proposal, subviews: subviews, cache: &cache)
    }
}
