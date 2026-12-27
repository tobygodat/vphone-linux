import SwiftUI

@main struct Forms: App {
    @State private var name = ""
    @State private var city = "Oslo"
    @State private var on = false

    var body: some Scene {
        WindowGroup {
            NavigationView {
                Form {
                    Section { Text("One") }
                    Section { Text("Two") }
                    Section(footer: Text("This footer is long enough that it needs a second line on a phone screen")) { Text("Three") }
                    Section { Text("Four") }
                    Section {
                        TextField("Trailing", text: $name).multilineTextAlignment(.trailing)
                        TextField("City", text: $city).multilineTextAlignment(.center)
                        TextField("Leading", text: $name)
                    }
                }
                .navigationBarTitle("Forms")
            }
        }
    }
}
