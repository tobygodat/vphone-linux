import SwiftUI

struct Box: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View { Color.gray.accessibilityElement().accessibilityLabel(name) }
}

struct Line: View {
    let name: String
    let height: Double
    var body: some View {
        HStack(spacing: 0) {
            Box("\(name) start").frame(width: 40, height: height)
            Spacer(minLength: 0)
            Box("\(name) end").frame(width: 40, height: height)
        }
    }
}

struct RowForms: View {
    @State private var page = 0

    var body: some View {
        VStack(spacing: 0) {
            Button("Next") { page += 1 }.frame(height: 40)
            switch page {
            case 0: List { heights }.listStyle(.plain)
            case 1: List { heights }
            case 2: List { modified }.listStyle(.plain)
            case 3: List { modified }
            case 4: List { several }.listStyle(.plain)
            default: List { several }
            }
        }
    }

    @ViewBuilder var heights: some View {
        Line(name: "10", height: 10)
        Line(name: "24", height: 24)
        Line(name: "30", height: 30)
        Line(name: "31", height: 31)
        Line(name: "44", height: 44)
        Line(name: "80", height: 80)
    }

    @ViewBuilder var modified: some View {
        Line(name: "insets", height: 30).listRowInsets(EdgeInsets(top: 3, leading: 5, bottom: 7, trailing: 11))
        Line(name: "zero", height: 60).listRowInsets(EdgeInsets())
        Line(name: "hidden", height: 30).listRowSeparator(.hidden)
        Line(name: "color", height: 30).listRowBackground(Color.red)
        Line(name: "back", height: 30).listRowBackground(Box("back view"))
        Line(name: "padded", height: 30).padding(10)
        Line(name: "framed", height: 30).frame(height: 70)
        Group { Line(name: "group a", height: 30); Line(name: "group b", height: 30) }.listRowInsets(EdgeInsets())
        Section { Line(name: "section", height: 30) }.listRowInsets(EdgeInsets(top: 0, leading: 40, bottom: 0, trailing: 0))
    }

    @ViewBuilder var several: some View {
        VStack(alignment: .leading) { Text("Two"); Text("lines").font(.caption) }
        HStack { Text("Left"); Spacer(); Text("Right") }
        Text("A long row that needs more than one line of text because it is wider than this phone is")
        Button("One button") {}
        HStack { Button("Left button") {}; Button("Right button") {} }
        ZStack { Box("layer").frame(height: 20); Text("over") }
        EmptyView()
        if page == 100 { Text("never") }
        Text("centered").frame(maxWidth: .infinity)
        Label("Label", systemImage: "star")
        HStack { Image(systemName: "star"); Text("symbol") }
        Divider()
        Text("Last")
    }
}
