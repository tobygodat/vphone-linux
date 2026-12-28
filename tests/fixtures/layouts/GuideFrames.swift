import SwiftUI

struct Box: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View { Color.gray.accessibilityElement().accessibilityLabel(name) }
}

extension VerticalAlignment {
    private enum Middle: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat { context[.bottom] }
    }
    static let middle = VerticalAlignment(Middle.self)
}

struct GuideFrames: View {
    @State private var page = 0
    var body: some View {
        VStack(spacing: 20) {
            Button("Next") { page += 1 }
            switch page {
            case 0:
                VStack(alignment: .leading, spacing: 0) {
                    Box("a one").frame(width: 80, height: 20)
                    Box("a moved").frame(width: 80, height: 20).alignmentGuide(.leading) { _ in -30 }
                    Box("a middle").frame(width: 80, height: 20).alignmentGuide(.leading) { $0[HorizontalAlignment.center] }
                    Box("a other guide").frame(width: 80, height: 20).alignmentGuide(.trailing) { _ in 500 }
                }
                HStack(alignment: .top, spacing: 0) {
                    Box("b one").frame(width: 40, height: 40)
                    Box("b low").frame(width: 40, height: 20).alignmentGuide(.top) { $0[.bottom] }
                    Box("b height").frame(width: 40, height: 20).alignmentGuide(.top) { $0.height * 2 }
                }
                ZStack(alignment: .topLeading) {
                    Box("c base").frame(width: 100, height: 60)
                    Box("c over").frame(width: 20, height: 20).alignmentGuide(.top) { $0.height / 2 }.alignmentGuide(.leading) { $0.width / 2 }
                }
            default:
                HStack(alignment: .middle, spacing: 0) {
                    VStack(spacing: 0) {
                        Box("d top").frame(width: 40, height: 20)
                        Box("d here").frame(width: 40, height: 30).alignmentGuide(.middle) { $0[VerticalAlignment.center] }
                    }
                    Box("d beside").frame(width: 40, height: 60).alignmentGuide(.middle) { $0[.top] }
                    Box("d default").frame(width: 40, height: 10)
                }
                Box("e base").frame(width: 100, height: 40).overlay(alignment: .topTrailing) {
                    Box("e badge").frame(width: 20, height: 20).alignmentGuide(.top) { $0[VerticalAlignment.center] }.alignmentGuide(.trailing) { $0[HorizontalAlignment.center] }
                }
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text("Line")
                    Box("f lifted").frame(width: 20, height: 20).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 5 }
                    Text("Small").font(.caption).alignmentGuide(.firstTextBaseline) { $0[.firstTextBaseline] + 4 }
                }
                VStack(alignment: .leading, spacing: 0) {
                    Box("g padded").frame(width: 40, height: 20).alignmentGuide(.leading) { _ in 10 }.padding(5)
                    Box("g plain").frame(width: 40, height: 20)
                }
                Box("h framed").frame(width: 20, height: 20).alignmentGuide(.leading) { _ in -15 }.frame(width: 100, height: 30, alignment: .leading)
            }
        }
    }
}
