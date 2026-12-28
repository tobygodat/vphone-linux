import SwiftUI

private let samples = [
    "55&deg;", "a &amp; b", "**bold** and *slanted*", "`code`", "~~gone~~", "[link](https://example.com)",
    "1. one\n2. two", "2 * 3 * 4", "snake_case_name",
]

struct MarkdownText: View {
    @State private var page = 0
    private let name = "a*b*"

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button("Next") { page += 1 }
            switch page {
            case 0: literals
            case 1: ForEach(samples, id: \.self) { Text($0) }
            case 2: ForEach(samples, id: \.self) { Text(verbatim: $0) }
            default: others
            }
        }
    }

    @ViewBuilder var literals: some View {
        Text("55&deg;")
        Text("a &amp; b")
        Text("**bold** and *slanted*")
        Text("`code`")
        Text("~~gone~~")
        Text("[link](https://example.com)")
        Text("1. one\n2. two")
        Text("2 * 3 * 4")
        Text("snake_case_name")
    }

    @ViewBuilder var others: some View {
        Text("**\(name)** &deg;")
        Button("**Save** &deg;") {}
        Label("**Save**", systemImage: "star")
        Text("Save").bold()
        Text("Save")
    }
}
