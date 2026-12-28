import SwiftUI

@main struct Shadows: App {
    private let red = Color(red: 1, green: 0, blue: 0)
    private let blue = Color(red: 0, green: 0, blue: 1)

    var body: some Scene {
        WindowGroup {
            VStack(spacing: 48) {
                HStack(spacing: 48) {
                    red.frame(width: 40, height: 40)
                        .shadow(color: blue, radius: 10, x: 10, y: 20)
                    red.frame(width: 40, height: 40)
                        .shadow(color: blue, radius: 0, x: 10, y: 20)
                }
                Text("Morning")
                    .font(.largeTitle)
                    .frame(width: 240, height: 100)
                    .background(.white)
                    .compositingGroup()
                    .shadow(color: .gray, radius: 10, x: -5, y: 5)
                Circle().fill(.red).frame(width: 80, height: 80)
                    .shadow(radius: 10)
            }
        }
    }
}
