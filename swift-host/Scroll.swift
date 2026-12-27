public enum Axis: String, Sendable, CaseIterable {
    case horizontal, vertical

    public struct Set: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let horizontal = Set(rawValue: 1)
        public static let vertical = Set(rawValue: 2)
    }
}

/// Shows its content from the start and clips the rest. Checks reach all of it, as they do in a list.
public struct ScrollView: View, Primitive {
    public let body: Group

    public init(_ axes: Axis.Set = .vertical, showsIndicators: Bool = true, @ViewBuilder content: () -> Group) {
        body = content().map { [Node(kind: "scroll", children: $0, scrollAxes: axes, ordered: true)] }
    }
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
