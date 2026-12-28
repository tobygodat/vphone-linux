import SwiftUI

struct Box: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View { Color.gray.accessibilityElement().accessibilityLabel(name) }
}

struct Order: LayoutValueKey { static let defaultValue = 0 }

func text(_ value: CGFloat?) -> String {
    guard let value else { return "nil" }
    return value == .infinity ? "inf" : String(format: "%.1f", value)
}

struct Flow: Layout {
    var gap: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { arrange(proposal.width ?? .infinity, subviews).size }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, point) in zip(subviews, arrange(bounds.width, subviews).points) {
            view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }
    func arrange(_ width: CGFloat, _ subviews: Subviews) -> (size: CGSize, points: [CGPoint]) {
        var points: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += row + gap; row = 0 }
            points.append(CGPoint(x: x, y: y))
            x += size.width + gap; row = max(row, size.height); widest = max(widest, x - gap)
        }
        return (CGSize(width: widest, height: y + row), points)
    }
}

struct Anchored: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { CGSize(width: 200, height: 120) }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let anchors: [UnitPoint] = [.topLeading, .center, .bottomTrailing, .top]
        for (index, view) in subviews.enumerated() where index < anchors.count {
            view.place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: anchors[index], proposal: ProposedViewSize(width: 40, height: 20))
        }
    }
}

struct Sorted: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { CGSize(width: proposal.replacingUnspecifiedDimensions().width, height: 30) }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for view in subviews.sorted(by: { $0[Order.self] < $1[Order.self] }) {
            view.place(at: CGPoint(x: x, y: bounds.minY), proposal: .init(width: 50, height: 30)); x += 60
        }
    }
}

struct Probe: Layout {
    let name: String
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let key = "\(name) offered \(text(proposal.width)) x \(text(proposal.height))"
        MainActor.assumeIsolated { if Seen.lines.insert(key).inserted { print(key) } }
        return proposal.replacingUnspecifiedDimensions(by: CGSize(width: 30, height: 30))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for view in subviews { view.place(at: bounds.origin, proposal: .init(bounds.size)) }
    }
}

enum Seen { @MainActor static var lines: Set<String> = [] }

struct LayoutForms: View {
    @State private var page = 0
    var body: some View {
        VStack(spacing: 12) {
            Button("Next") { page += 1 }
            switch page {
            case 0:
                Flow { ForEach(0..<9, id: \.self) { index in Box("flow \(index)").frame(width: 60 + CGFloat(index * 7), height: index == 3 ? 40 : 24) } }.background(Box("flow"))
                Flow(gap: 4) { ForEach(["one", "three", "seventeen", "two"], id: \.self) { Text($0) } }.frame(width: 120, alignment: .leading).background(Box("narrow"))
                Anchored { Box("a topLeading"); Box("b center"); Box("c bottomTrailing"); Box("d top"); Box("e never placed").frame(width: 10, height: 10) }.background(Box("anchored"))
                Sorted { Box("s third").layoutValue(key: Order.self, value: 3); Box("s first"); Box("s second").layoutValue(key: Order.self, value: 2) }
            case 1:
                HStack { Probe(name: "in HStack") { Box("p1") }; Text("Beside") }.frame(height: 50)
                Probe(name: "fixed") { Box("p2") }.fixedSize()
                Probe(name: "fixed across") { Box("p3") }.fixedSize(horizontal: true, vertical: false).frame(height: 30)
                Probe(name: "framed") { Box("p4") }.frame(width: 90, height: 40)
                Probe(name: "ratio") { Box("p5") }.aspectRatio(2, contentMode: .fit).frame(width: 100, height: 100)
                Probe(name: "padded") { Box("p6") }.padding(10).frame(width: 100, height: 60)
                Probe(name: "ideal") { Box("p7") }.frame(minWidth: 10, idealWidth: 70, maxWidth: 80, minHeight: 10, idealHeight: 20, maxHeight: 25).fixedSize()
            default:
                ScrollView { Probe(name: "scrolled") { Box("p8") } }.frame(height: 60)
                ScrollView(.horizontal) { Probe(name: "scrolled across") { Box("p9") } }.frame(height: 60)
                Color.clear.frame(width: 80, height: 40).overlay { Probe(name: "overlay") { Box("p10") } }
                Grid { GridRow { Probe(name: "in Grid") { Box("p11") }; Box("beside").frame(width: 40, height: 20) } }.frame(width: 200, height: 40)
                Probe(name: "empty") { }.background(Box("p12")).frame(width: 50, height: 20)
            }
        }
    }
}
