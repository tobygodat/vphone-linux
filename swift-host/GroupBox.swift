/// Views on a card, with a label above them at the leading edge.
public struct GroupBox: View {
    private let label: Group?
    private let content: Group

    public init(@ViewBuilder content: () -> Group) { (label, self.content) = (nil, content()) }
    public init(@ViewBuilder content: () -> Group, @ViewBuilder label: () -> Group) { (self.label, self.content) = (label(), content()) }
    @_disfavoredOverload public init(_ title: some StringProtocol, @ViewBuilder content: () -> Group) {
        self.init(content: content) { Text(String(title)) }
    }

    public var body: Group {
        VStack {
            if let label {
                HStack(spacing: 0) {
                    label.font(.headline)
                    Spacer(minLength: 0)
                }
            }
            content
        }
        .padding()
        .background(Color(light: Color(hex: "#f2f2f7"), dark: Color(hex: "#1c1c1e")), in: RoundedRectangle(cornerRadius: 12))
        .group
    }
}

/// Where `scenePadding` keeps views off the edges of the screen.
public struct ScenePadding: Equatable, Sendable {
    public static let minimum = ScenePadding(), navigationBar = ScenePadding()
}

extension View {
    /// 16 points on an iPhone.
    public func scenePadding(_ edges: Edge.Set = .all) -> some View { padding(edges) }
    public func scenePadding(_ padding: ScenePadding, edges: Edge.Set = .all) -> some View { self.padding(edges) }
}
