import SwiftUI

struct Box: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View { Color.gray.frame(height: 30).accessibilityElement().accessibilityLabel(name) }
}

/// The first pages of the reference case of this name: spacing of rows and sections.
struct ListSpacing: View {
    @State private var page = 0

    var body: some View {
        VStack(spacing: 0) {
            Button("Next") { page += 1 }.frame(height: 40)
            switch page {
            case 0: List { rows }.listRowSpacing(12)
            case 1: List { rows }.listStyle(.plain).listRowSpacing(12)
            case 2: List { rows }.listRowSpacing(0)
            default: List { rows }.listSectionSpacing(.custom(40))
            }
        }
    }

    @ViewBuilder var rows: some View {
        Section("First") { Box("a"); Box("b") }
        Section { Box("c") } footer: { Text("Foot") }
    }
}
