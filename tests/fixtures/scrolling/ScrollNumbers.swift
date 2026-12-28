import SwiftUI

struct Numbers: Equatable {
    var text: String
    init(_ g: ScrollGeometry) {
        func f(_ v: CGFloat) -> String { String(format: "%.1f", v) }
        text = "offset \(f(g.contentOffset.x)) \(f(g.contentOffset.y)) content \(f(g.contentSize.width)) \(f(g.contentSize.height)) "
            + "insets \(f(g.contentInsets.top)) \(f(g.contentInsets.leading)) \(f(g.contentInsets.bottom)) \(f(g.contentInsets.trailing)) "
            + "container \(f(g.containerSize.width)) \(f(g.containerSize.height)) visible \(f(g.visibleRect.minY)) \(f(g.visibleRect.maxY))"
    }
}

/// The geometry a scroll view reports, and where its position goes, without animation.
struct ScrollNumbers: View {
    @State private var page = 0
    @State private var numbers = "none"
    @State private var position = ScrollPosition(idType: Int.self)
    @State private var row: Int?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Next") { page += 1 }
                Button("To 10") { position.scrollTo(id: 10, anchor: .top); row = 10 }
                Button("To y 95") { position.scrollTo(y: 95) }
                Button("To end") { position.scrollTo(edge: .bottom) }
                Button("To top") { position.scrollTo(edge: .top); row = 0 }
            }
            Text(numbers).font(.system(size: 9))
            Text(verbatim: "id \(position.viewID(type: Int.self) ?? -1) edge \(position.edge.map { "\($0)" } ?? "nil") y \(position.y.map { "\($0)" } ?? "nil") by user \(position.isPositionedByUser) row \(row ?? -1)")
                .font(.system(size: 9))
            Group {
                switch page {
                case 0: ScrollView { rows }.scrollPosition($position)
                case 1: ScrollView { rows }.contentMargins(.vertical, 20, for: .scrollContent).scrollPosition($position)
                case 2: ScrollView { rows }.safeAreaInset(edge: .bottom, spacing: 0) { Text("bar").frame(height: 40) }.scrollPosition($position)
                case 3: ScrollView { rows }.defaultScrollAnchor(.bottom)
                case 4: ScrollView { rows }.defaultScrollAnchor(.center)
                case 5: ScrollView { rows.scrollTargetLayout() }.scrollPosition(id: $row)
                case 6: ScrollView { rows.scrollTargetLayout() }.scrollPosition(id: $row, anchor: .center)
                case 7: ScrollView { Text("short") }.defaultScrollAnchor(.bottom)
                default:
                    ScrollView(.horizontal) {
                        HStack(spacing: 10) {
                            ForEach(0..<6, id: \.self) { Text("h \($0)").containerRelativeFrame(.horizontal, count: 3, span: 1, spacing: 10) }
                        }
                    }
                }
            }
            .onScrollGeometryChange(for: Numbers.self) { Numbers($0) } action: { _, new in numbers = new.text }
            .frame(height: 200)
        }
        .onChange(of: row) { print("row \($0 ?? -1) to \($1 ?? -1)") }
    }

    var rows: some View {
        VStack(spacing: 0) { ForEach(0..<30, id: \.self) { Text("r \($0)").frame(height: 30).frame(maxWidth: .infinity) } }
    }
}
