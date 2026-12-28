import SwiftUI

struct Box: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View { Color.gray.frame(height: 30).accessibilityElement().accessibilityLabel(name) }
}

/// Pages of the reference case of this name: spacing of rows and sections, margins, and minimum heights.
struct ListSpacing: View {
    @State private var page = 0

    var body: some View {
        VStack(spacing: 0) {
            Button("Next") { page += 1 }.frame(height: 40)
            switch page {
            case 0: List { rows }.listRowSpacing(12)
            case 1: List { rows }.listStyle(.plain).listRowSpacing(12)
            case 2: List { rows }.listRowSpacing(0)
            case 3: List { rows }.listSectionSpacing(.custom(40))
            case 4: List { Section { Box("a") }.listSectionSpacing(60); Section { Box("b") }.listSectionSpacing(.compact); Section { Box("c") } }
            case 5: List { rows }.contentMargins(.horizontal, 50, for: .scrollContent)
            case 6: List { rows }.contentMargins(.top, 0, for: .scrollContent)
            case 7: List { rows }.contentMargins(.top, 70, for: .automatic)
            case 8: List { rows }.environment(\.defaultMinListRowHeight, 80)
            default: List { rows }.environment(\.defaultMinListHeaderHeight, 90)
            }
        }
    }

    @ViewBuilder var rows: some View {
        Section("First") { Box("a"); Box("b") }
        Section { Box("c") } footer: { Text("Foot") }
    }
}
