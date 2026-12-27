import SwiftUI

@main struct Buttons: App {
    var body: some Scene {
        WindowGroup {
            VStack {
                Button("Unset") {}
                Button("Own") {}.font(.system(size: 40)).foregroundColor(.red)
                VStack { Button("Parent") {} }.font(.system(size: 40)).foregroundStyle(.red)
                Button("Tint") {}.tint(.red)
                Button("Inside") {}.font(.system(size: 40)).disabled(true)
                Button("Bordered") {}.buttonStyle(.bordered).font(.footnote)
                Button("Prominent") {}.buttonStyle(.borderedProminent).foregroundColor(.black).font(.title3)
                Menu("Menu") { Button("Item") {} }.font(.system(size: 40)).foregroundColor(.red)
                Menu("Tinted") { Button("Item") {} }.tint(.red)
                List { Section { Text("Row") } header: { HStack { Text("Header"); Button("All") {} } } }
            }
        }
    }
}
