import SwiftUI

@main
struct EdgesApp: App {
    @State private var search = ""

    var body: some Scene {
        WindowGroup {
            TabView {
                NavigationView {
                    List { Text("Row") }.navigationTitle("Listed").searchable(text: $search)
                }
                .tabItem { Label("List", systemImage: "list.bullet") }
                VStack {
                    Text("Colored")
                    Spacer()
                }
                .frame(maxWidth: .infinity)
                .background(Color(red: 1, green: 0, blue: 0))
                .tabItem { Label("Color", systemImage: "circle") }
                Button("Under") { search = "pressed" }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(red: 0, green: 0, blue: 1), ignoresSafeAreaEdges: [])
                    .tabItem { Label("Kept", systemImage: "square") }
                ScrollView {
                    ForEach(0..<30, id: \.self) { index in
                        Button("Line \(index)") {}.frame(maxWidth: .infinity, minHeight: 60).background(.green)
                    }
                }
                .edgesIgnoringSafeArea(.all)
                .tabItem { Label("Lines", systemImage: "line.3.horizontal") }
            }
        }
    }
}
