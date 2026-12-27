import SwiftUI

struct Box: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View { Color.gray.accessibilityElement().accessibilityLabel(name) }
}

struct ScrollLayout: View {
    @State private var count = 2
    var body: some View {
        VStack(spacing: 0) {
            Button("Twenty") { count = 20 }.frame(height: 30)
            ScrollView {
                VStack { ForEach(1...count, id: \.self) { Text("a \($0)") } }
            }.frame(height: 100)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    Box("b one").frame(width: 30, height: 20)
                    Box("b two").frame(width: 500, height: 25)
                    Text("b offscreen")
                }
            }
            ScrollView { Text("c first"); Text("c second") }.frame(height: 80)
            ScrollView { Box("d flexible"); Text("d wide").frame(maxWidth: .infinity, alignment: .leading) }.frame(height: 60)
            ScrollView { VStack(alignment: .leading) { Text("e leading") } }.frame(height: 40)
            ScrollView(.horizontal) { Text("f short") }.frame(height: 40)
            ScrollView([.horizontal, .vertical]) { Box("g both").frame(width: 50, height: 20) }.frame(height: 60)
            ScrollView { Text("h rest") }
            Box("below").frame(height: 20)
        }
    }
}
