import SwiftUI

struct Box: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View { Color.gray.accessibilityElement().accessibilityLabel(name) }
}

struct EffectFrames: View {
    @State private var page = 0
    @State private var taps = 0

    var body: some View {
        VStack(spacing: 20) {
            Button("Next") { page += 1 }
            Text("taps \(taps)")
            switch page {
            case 0:
                HStack(spacing: 0) {
                    Box("a offset").frame(width: 40, height: 40).offset(x: 10, y: 5)
                    Box("a beside").frame(width: 40, height: 40)
                }
                Box("b behind").frame(width: 60, height: 30).offset(y: 8).background(Box("b back"))
                Box("c scaled").frame(width: 40, height: 40).scaleEffect(2, anchor: .leading)
                Box("d turned").frame(width: 80, height: 20).rotationEffect(.degrees(90))
                Box("e slanted").frame(width: 60, height: 60).rotationEffect(.degrees(45), anchor: .topLeading)
                Box("f placed").frame(width: 20, height: 20).position(x: 50, y: 30)
            case 1:
                Box("a base").frame(width: 100, height: 60)
                    .overlay(alignment: .topTrailing) { Box("a over").frame(width: 30, height: 30) }
                Box("b base").frame(width: 100, height: 60).overlay(Box("b fills").padding(10))
                Box("c wide").frame(width: 200, height: 60).frame(width: 100, height: 30).clipped()
                Box("d shadow").frame(width: 100, height: 30).shadow(radius: 10)
                Box("e clipped").frame(width: 100, height: 30).clipShape(Circle())
                HStack(spacing: 0) {
                    Text("Shown").hidden()
                    Box("f beside").frame(width: 40, height: 20)
                }
            case 2:
                Text("half").opacity(0.5)
                Text("faint").opacity(0.01)
                Text("gone").opacity(0)
                Text("hidden").hidden()
                Text("flat").scaleEffect(0)
                Text("outside").offset(x: 1000)
                Button("Faint button") { taps += 1 }.opacity(0.01)
                Button("Gone button") { taps += 10 }.opacity(0)
                Button("Moved button") { taps += 100 }.offset(x: 40)
                VStack { Text("in a clear stack") }.opacity(0)
            default:
                Text("under").overlay { Text("over") }
                Text("done").overlay { Text("unseen").opacity(0) }
            }
        }
    }
}
