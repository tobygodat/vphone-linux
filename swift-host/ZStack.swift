// A file of its own, so that apps without a ZStack don't link it.

public struct ZStack: View, Primitive {
    public let body: Group
    public init(alignment: Alignment = .center, @ViewBuilder content: () -> Group) {
        body = content().map { [Node(kind: "layers", children: $0, layerAlignment: alignment)] }
    }
}
