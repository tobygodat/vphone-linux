import SwiftUI
import UIKit

@main struct FieldSizes: App {
    var body: some Scene { WindowGroup { Inbox() } }
}

struct FolderSearch: UIViewRepresentable {
    func makeUIView(context: Context) -> UISearchBar {
        let bar = UISearchBar()
        bar.placeholder = "Folders"
        return bar
    }
    func updateUIView(_ bar: UISearchBar, context: Context) {}
}

struct Inbox: View {
    @State private var query = ""
    @State private var draft = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                FolderSearch()
                Text("Messages")
                HStack {
                    TextField("", text: $draft)
                        .padding(6)
                        .background(Color.white)
                    Button("Send") { draft = "" }
                }
                .padding(12)
                .background(Color.gray.opacity(0.25))
                TextField("User name", text: .constant(""))
                    .multilineTextAlignment(.trailing)
                    .padding(.horizontal, 12)
                Color.clear
            }
            .searchable(text: $query, prompt: "Search messages, senders, dates and attachments")
        }
    }
}
