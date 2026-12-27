import SwiftUI

struct Box: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View { Color.gray.accessibilityElement().accessibilityLabel(name) }
}

struct BackgroundLayers: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("a text").background(Box("a behind"))
            Text("b text").padding(10).background(Box("b behind"))
            Text("c text").background(Box("c behind")).padding(10)
            Text("d text").padding(10).background(Box("d inner")).padding(6).background(Box("d outer"))
            Text("e a long text").background(alignment: .topLeading) { Box("e small").frame(width: 10, height: 5) }
            Text("f a long text").background(Box("f trailing").frame(width: 10, height: 5), alignment: .trailing)
            Text("g").background { Box("g larger").frame(width: 60, height: 30) }
            Text("h a long text").background { Text("h one"); Box("h two").frame(width: 5, height: 5) }
            Text("i text").frame(maxWidth: .infinity).background(Box("i behind"))
            Text("j text").background(Box("j behind")).frame(maxWidth: .infinity)
            Text("k text").background(Circle().fill(.gray)).accessibilityLabel("k circle")
        }
    }
}
