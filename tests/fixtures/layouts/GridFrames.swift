import SwiftUI

struct Box: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View { Color.gray.accessibilityElement().accessibilityLabel(name) }
}

struct GridFrames: View {
    @State private var page = 0

    var body: some View {
        VStack(spacing: 0) {
            Button("Next") { page += 1 }.frame(height: 40)
            switch page {
            case 0:
                grid([GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())])
                grid([GridItem(.flexible(), spacing: 4), GridItem(.flexible(), spacing: 20), GridItem(.flexible())], spacing: 6)
                grid([GridItem(.fixed(50)), GridItem(.flexible()), GridItem(.fixed(70))])
                grid([GridItem(.fixed(50)), GridItem(.fixed(70))])
            case 1:
                grid([GridItem(.adaptive(minimum: 80))])
                grid([GridItem(.adaptive(minimum: 80, maximum: 90), spacing: 5)], spacing: 5)
                grid([GridItem(.flexible(minimum: 100, maximum: 120)), GridItem(.flexible())])
                grid([GridItem(.fixed(60)), GridItem(.adaptive(minimum: 50), spacing: 3)])
            case 2:
                LazyVGrid(columns: [GridItem(.flexible(), alignment: .topLeading), GridItem(.flexible(), alignment: .bottom)], alignment: .leading, spacing: 8) {
                    Box("a").frame(width: 30, height: 10); Box("b").frame(width: 30, height: 40)
                    Box("c").frame(width: 30, height: 50); Box("d").frame(width: 30, height: 20)
                    Text("Text cell"); Text("Two\nlines")
                }
                LazyVGrid(columns: [GridItem(.fixed(50)), GridItem(.fixed(50))], alignment: .trailing) {
                    ForEach(0..<3, id: \.self) { Box("t\($0)").frame(height: 10) }
                }
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())]) {
                    Section { Box("s1").frame(height: 10); Box("s2").frame(height: 10); Box("s3").frame(height: 10) } header: { Box("head").frame(height: 15) } footer: { Box("foot").frame(height: 15) }
                    Section { Box("s4").frame(height: 10) }
                }
            case 3:
                ScrollView(.horizontal) {
                    LazyHGrid(rows: [GridItem(.fixed(30)), GridItem(.flexible())], spacing: 7) {
                        ForEach(0..<5, id: \.self) { Box("h\($0)").frame(width: 40) }
                    }
                }.frame(height: 100)
                ScrollView { LazyVStack(alignment: .leading) { Box("l1").frame(width: 50, height: 10); Text("one"); Text("two"); Box("l2").frame(width: 60, height: 10) } }.frame(height: 100)
                ScrollView { LazyVStack { Text("narrow") }.background(Box("behind")) }.frame(height: 60)
                ScrollView(.horizontal) { LazyHStack { Box("x1").frame(width: 20, height: 10); Text("x2") }.background(Box("behind h")) }.frame(height: 60)
            default:
                Grid {
                    GridRow { Box("p").frame(width: 30, height: 10); Text("Longer text"); Box("q").frame(width: 10, height: 30) }
                    GridRow { Text("Name"); Box("r").frame(width: 20, height: 10) }
                    Box("wide").frame(height: 5)
                    GridRow { Box("two").frame(height: 8).gridCellColumns(2); Box("u").frame(width: 5, height: 5) }
                }
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 3, verticalSpacing: 4) {
                    GridRow { Text("L"); Text("Right").gridColumnAlignment(.trailing) }
                    GridRow(alignment: .top) { Text("Left one"); Box("v").frame(width: 100, height: 40) }
                    Divider()
                    GridRow { Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]); Box("w").frame(width: 9, height: 9).gridCellAnchor(.bottomTrailing) }
                }
            }
        }
    }

    func grid(_ columns: [GridItem], spacing: Double? = nil) -> some View {
        LazyVGrid(columns: columns, spacing: spacing.map { CGFloat($0) }) { ForEach(0..<5, id: \.self) { Box("\(columns.count) \(spacing ?? 0) \($0)").frame(height: 20) } }
    }
}
