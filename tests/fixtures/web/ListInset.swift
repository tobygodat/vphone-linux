import SwiftUI

@main
struct ListInset: App {
    @State private var page = 0

    var body: some Scene {
        WindowGroup {
            NavigationView {
                Group {
                    if page == 0 {
                        List { Button("Regular") { page = 1 } }
                    } else if page == 1 {
                        VStack {
                            List { Button("Extended") { page = 2 } }
                        }
                        .edgesIgnoringSafeArea(.all)
                    } else {
                        ScrollView { Text("Bleed") }
                            .edgesIgnoringSafeArea(.all)
                    }
                }
                .navigationTitle("Stories")
            }
        }
    }
}
