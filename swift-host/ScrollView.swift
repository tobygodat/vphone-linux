/// Shows its content from the start and clips the rest. Checks reach all of it, as they do in a list.
public struct ScrollView: View, Primitive {
    public let body: Group

    public init(_ axes: Axis.Set = .vertical, showsIndicators: Bool = true, @ViewBuilder content: () -> Group) {
        let content = content()
        body = Group { tree in
            let spot = tree.scrollSpot()
            spot.rules = tree.environment[.scrollRules, default: nil]
            spot.rules?.claim(spot)
            #if VPHONE_EVENTUALLY
            Panner.watch(spot, in: tree)
            #endif
            return [Node(kind: "scroll", children: tree.render(content), ordered: true, extras: NodeExtrasBox(NodeExtras(scrollAxes: axes, spot: spot)))]
        }
    }
}
