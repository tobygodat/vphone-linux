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

/// The space that `contentMargins` puts around the content of a scroll view: above, leading, below and trailing.
final class MarginNote: Note {
    let margins: [Double?]
    init(_ margins: [Double?]) { self.margins = margins }
    override func json() -> String {
        margins.allSatisfy { $0 == nil } ? "" : ",\"margins\":[\(margins.map { $0.map { "\($0)" } ?? "null" }.joined(separator: ","))]"
    }
}

extension Node {
    var margins: [Double?] { (list as? MarginNote)?.margins ?? [nil, nil, nil, nil] }
}

extension View {
    /// Runs the action when the view was not on the screen before, then builds the screen again.
    public func onAppear(perform action: (() -> Void)? = nil) -> some View {
        guard let action else { return group }
        let group = group
        return Group { $0.render(group, onAppear: action) }
    }

    /// Runs the action when the view is no longer on the screen, then builds the screen again.
    public func onDisappear(perform action: (() -> Void)? = nil) -> some View {
        guard let action else { return group }
        let group = group
        return Group { $0.render(group, onDisappear: action) }
    }
}
