/// A picture, a title, a description and buttons in the middle of the space it gets. Its sizes and spacing are an estimate.
public struct ContentUnavailableView: View, Primitive {
    public let body: Group

    public init(
        @ViewBuilder label: () -> Group, @ViewBuilder description: () -> Group = { Group {} }, @ViewBuilder actions: () -> Group = { Group {} }
    ) {
        let (label, description, actions) = (label(), description(), actions())
        body = VStack(spacing: 16) {
            VStack(spacing: 6) {
                label.labelStyle(EmptyStateLabelStyle()).font(.title2.bold())
                description.font(.subheadline).foregroundStyle(.secondary)
            }
            actions
        }.multilineTextAlignment(.center).padding().frame(maxWidth: .infinity, maxHeight: .infinity).group
    }
    @_disfavoredOverload public init(_ title: some StringProtocol, systemImage: String, description: Text? = nil) {
        self.init { Label(String(title), systemImage: systemImage) } description: { if let description { description } }
    }

    public static var search: ContentUnavailableView { searched(for: "No Results") }
    public static func search(text: String) -> ContentUnavailableView {
        searched(for: text.isEmpty ? "No Results" : "No Results for “\(text)”")
    }
    private static func searched(for title: String) -> ContentUnavailableView {
        ContentUnavailableView(title, systemImage: "magnifyingglass", description: Text(verbatim: "Check the spelling or try a new search."))
    }
}

private struct EmptyStateLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 14) {
            configuration.icon.font(.system(size: 48)).foregroundStyle(.secondary)
            configuration.title
        }
    }
}
