import SwiftUI

@main
class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        window = UIWindow(frame: UIScreen.main.bounds)
        window?.rootViewController = UIHostingController(rootView: EdgesView())
        window?.makeKeyAndVisible()
        return true
    }
}

struct EdgesView: View {
    @State private var search = ""
    @State private var pressed = 0

    var body: some View {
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
                    Text("Line \(index), \(pressed)").frame(maxWidth: .infinity, minHeight: 60).background(.green)
                        .onTapGesture { pressed += 1 }
                }
            }
            .edgesIgnoringSafeArea(.all)
            .tabItem { Label("Lines", systemImage: "line.3.horizontal") }
        }
    }
}
