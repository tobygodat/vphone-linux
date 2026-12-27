import SwiftUI

@main struct Controls: App {
    var body: some Scene { WindowGroup { Panel() } }
}

struct Panel: View {
    @State private var speed = 2.0
    @State private var guests = 1
    @State private var size = "Small"
    @State private var tab = "One"
    @State private var loaded = "Waiting"
    @State private var price = 24.0
    private let day = Date(timeIntervalSince1970: 86_400 * 200)

    var body: some View {
        Form {
            Slider(value: $speed, in: 0...10) { Text("Speed") }
            Text("Speed is \(Int(speed))")
            Stepper("Guests", value: $guests, in: 0...3)
            Text("\(guests) guests")
            Picker("Size", selection: $size) { ForEach(["Small", "Large"], id: \.self) { Text($0) } }
            Picker("Tab", selection: $tab) { ForEach(["One", "Two"], id: \.self) { Text($0) } }.pickerStyle(.segmented)
            Text("\(size), \(tab)")
            Text(price, format: .currency(code: "USD"))
            Text(day, format: .dateTime.year().month().day())
            Text(loaded).task {
                try? await Task.sleep(for: .milliseconds(150))
                loaded = "Loaded"
            }
        }
    }
}
