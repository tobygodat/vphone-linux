import SwiftUI

struct Box: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View { Color.gray.accessibilityElement().accessibilityLabel(name) }
}

struct Kept: View {
    let name: String, width: CGFloat, height: CGFloat
    @State private var count = 0
    var body: some View {
        Button("\(name) \(count)") { count += 1 }
            .font(.caption2).frame(width: width, height: height).background(Box("box \(name)"))
            .onAppear { print("\(name) appears") }.onDisappear { print("\(name) goes") }
    }
}

struct LayoutSwaps: View {
    @State private var tall = false
    @State private var taps = 0
    var body: some View {
        let layout = tall ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(alignment: .bottom, spacing: 20))
        VStack(spacing: 16) {
            Button("Turn") { tall.toggle() }
            layout {
                Kept(name: "one", width: 40, height: 20)
                Kept(name: "two", width: 60, height: 44)
                Spacer().frame(width: 5, height: 5)
                Kept(name: "three", width: 30, height: 30)
            }.background(Box("any"))
            HStackLayout(spacing: 4) { Box("h1").frame(width: 20, height: 20); Box("h2").frame(width: 20, height: 30) }.background(Box("h"))
            VStackLayout(spacing: 3) { Box("v1").frame(width: 20, height: 10); Box("v2").frame(width: 30, height: 10) }.background(Box("v"))
            ZStackLayout(alignment: .topTrailing) { Box("z1").frame(width: 60, height: 30); Box("z2").frame(width: 20, height: 10) }.background(Box("z"))
            GridLayout(horizontalSpacing: 5, verticalSpacing: 2) { GridRow { Box("g1").frame(width: 20, height: 10); Box("g2").frame(width: 30, height: 10) }; GridRow { Box("g3").frame(width: 40, height: 10) } }.background(Box("g"))
        }
    }
}
