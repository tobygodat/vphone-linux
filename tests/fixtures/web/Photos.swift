import SwiftUI
import UIKit

@main struct Photos: App {
    var body: some Scene { WindowGroup { Gallery() } }
}

struct Gallery: View {
    @State private var photo: UIImage?

    var body: some View {
        VStack {
            if let photo {
                Text("Portrait")
                Image(uiImage: photo).resizable().frame(width: 50, height: 70)
            }
            AsyncImage(url: URL(string: "https://gallery.example/landscape")) { phase in
                if let image = phase.image {
                    Text("Landscape")
                    image.resizable().frame(width: 90, height: 40)
                } else {
                    Text("Loading")
                }
            }
            AsyncImage(url: URL(string: "https://gallery.example/broken")) { phase in
                if phase.error != nil { Text("Damaged") }
            }
        }
        .task {
            let url = URL(string: "https://gallery.example/portrait")!
            if let (data, _) = try? await URLSession.shared.data(from: url) {
                photo = UIImage(data: data)
            }
        }
    }
}
