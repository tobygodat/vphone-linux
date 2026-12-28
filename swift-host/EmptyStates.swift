/// A picture, a title, a description and buttons in the middle of the space it gets. Sizes and spacing as recorded on iOS 27.2 in EmptyStates.
public struct ContentUnavailableView: View, Primitive {
    public let body: Group

    public init(
        @ViewBuilder label: () -> Group, @ViewBuilder description: () -> Group = { Group {} }, @ViewBuilder actions: () -> Group = { Group {} }
    ) {
        let (label, description, actions) = (label(), description(), actions())
        // Apple keeps 32 at the sides. Half a point less, because type runs 0.4% wider here and the text of a search just fits.
        body = VStack(spacing: 30) {
            VStack(spacing: 3) {
                label.labelStyle(EmptyStateLabelStyle()).font(.title3.bold())
                description.font(.title3).foregroundStyle(.secondary)
            }.padding(.top, 10.0 / 3)
            // Without buttons, the room above them stays.
            VStack(spacing: 15) { actions }.font(.subheadline)
        }.multilineTextAlignment(.center).padding(.horizontal, 31.5).frame(maxWidth: .infinity, maxHeight: .infinity).group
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
        VStack(spacing: 50.0 / 3) {
            configuration.icon.font(.system(size: 40)).foregroundStyle(.secondary)
            configuration.title
        }
    }
}
