import SwiftUI

@MainActor class Model { let name = "Ada" }

struct Page_Previews: PreviewProvider {
    static var model = Model()
    static var previews: some View { Text(model.name) }
}

@main struct Labels: App {
    var body: some Scene {
        WindowGroup {
            NavigationStack {
                VStack {
                    Button {} label: { Text("Left"); Spacer(); Text("Right") }
                    Button {} label: { Text("Plain left"); Text("Plain right") }.buttonStyle(.plain)
                    NavigationLink { Text("Page") } label: { Text("Out left"); Text("Out right") }
                    Text(MeasurementFormatter().string(from: UnitDuration.seconds))
                    Text(MeasurementFormatter().string(from: Measurement(value: 1234.5, unit: UnitFrequency.hertz)))
                    List { NavigationLink { Text("Page") } label: { Text("In left"); Spacer(); Text("In right") } }
                }
            }
        }
    }
}
