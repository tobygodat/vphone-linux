import SwiftUI

@main struct Ribbon: App {
    @State private var picked = "None"

    func tile(_ name: String, _ width: CGFloat) -> some View {
        ZStack(alignment: .bottom) {
            Color.blue.frame(width: width, height: 130)
            HStack(spacing: 0) {
                Text("Stop")
                Spacer()
                Button(name) { picked = name }
            }
            .background(LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom))
        }
    }

    var body: some Scene {
        WindowGroup {
            VStack {
                Text("Selected: \(picked)")
                ScrollView(.horizontal) {
                    HStack(spacing: 12) {
                        tile("East", 160)
                        tile("West", 134)
                        ZStack {
                            Color.orange.frame(width: 64, height: 130)
                            Text("A")
                        }
                    }
                }.frame(height: 160)
            }
        }
    }
}
