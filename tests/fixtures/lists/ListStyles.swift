import SwiftUI

struct ListStyles: View {
    @State private var style = 0

    var body: some View {
        VStack(spacing: 0) {
            Button("Next") { style += 1 }.frame(height: 40)
            switch style {
            case 0: List { rows }
            case 1: List { rows }.listStyle(.plain)
            case 2: List { rows }.listStyle(.inset)
            case 3: List { rows }.listStyle(.grouped)
            case 4: List { rows }.listStyle(.insetGrouped)
            case 5: List { rows }.listStyle(.sidebar)
            case 6: Form { rows }
            case 7: List { rows }.listStyle(.plain).environment(\.defaultMinListRowHeight, 20)
            case 8: List { Section("Compact") { Text("a") }; Section { Text("b") } }.listSectionSpacing(.compact)
            case 9: List { Section("Ten") { Text("a") }; Section { Text("b") } }.listSectionSpacing(10)
            case 10: List { Section { Text("a") }; Section { Text("b") } }
            default: List { Section("Raised") { Text("a") }.headerProminence(.increased); Text("loose"); Section("Next") { Text("b") } }
            }
        }
    }

    @ViewBuilder var rows: some View {
        Text("Loose")
        Section("Title") {
            Text("A")
            Text("B")
        }
        Section {
            Text("C")
        } header: {
            Text("Header")
        } footer: {
            Text("Footer")
        }
        Section {
            Text("D")
        } footer: {
            Text("A footer that is long enough to need a second line on this phone, as many settings screens have")
        }
        Section { Text("E") }
        Text("Last")
    }
}
