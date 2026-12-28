import SwiftUI

/// What a path says about itself.
struct PathValues: View {
    private func show(_ name: String, _ path: Path) {
        let r = path.boundingRect
        func short(_ value: CGFloat) -> String { value.isFinite ? String(format: "%.2f", value) : "\(value)" }
        let point = path.currentPoint.map { "\(short($0.x)) \(short($0.y))" } ?? "none"
        print("\(name): empty \(path.isEmpty), box \(short(r.minX)) \(short(r.minY)) \(short(r.width)) \(short(r.height)), at \(point), "
              + "holds 50 50 \(path.contains(CGPoint(x: 50, y: 50))), even odd \(path.contains(CGPoint(x: 50, y: 50), eoFill: true))")
        print("\(name): \(path.description)")
    }

    private func printAll() {
        let box = CGRect(x: 20, y: 20, width: 60, height: 40)
        show("nothing", Path())
        show("move", Path { $0.move(to: CGPoint(x: 5, y: 6)) })
        show("line", Path { $0.move(to: CGPoint(x: 5, y: 6)); $0.addLine(to: CGPoint(x: 9, y: 9.5)) })
        show("line first", Path { $0.addLine(to: CGPoint(x: 9, y: 9)) })
        show("closed", Path { $0.move(to: CGPoint(x: 10, y: 10)); $0.addLines([CGPoint(x: 10, y: 10), CGPoint(x: 90, y: 10), CGPoint(x: 50, y: 90)]); $0.closeSubpath() })
        show("curve", Path { $0.move(to: CGPoint(x: 0, y: 50)); $0.addCurve(to: CGPoint(x: 100, y: 50), control1: CGPoint(x: 0, y: 0), control2: CGPoint(x: 100, y: 0)) })
        show("quad", Path { $0.move(to: CGPoint(x: 0, y: 50)); $0.addQuadCurve(to: CGPoint(x: 100, y: 50), control: CGPoint(x: 50, y: 0)) })
        show("arc", Path { $0.addArc(center: CGPoint(x: 50, y: 50), radius: 30, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false) })
        show("arc back", Path { $0.addArc(center: CGPoint(x: 50, y: 50), radius: 30, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: true) })
        show("rect", Path(box))
        show("ellipse", Path(ellipseIn: box))
        show("rounded", Path(roundedRect: box, cornerRadius: 10))
        show("twice", Path { $0.addRect(box); $0.addRect(box) })
        show("moved", Path(box).applying(CGAffineTransform(translationX: 5, y: 5)))
        show("trimmed", Path(box).trimmedPath(from: 0, to: 0.5))
        show("stroked", Path(box).strokedPath(StrokeStyle(lineWidth: 10)))
        show("circle", Circle().path(in: box))
        show("capsule", Capsule().path(in: box))
        print("same", Path(box) == Path(box), Path(box) == Path(ellipseIn: box))
        var count = 0
        Path(ellipseIn: box).forEach { _ in count += 1 }
        print("elements", count)
    }

    var body: some View { Button("Print") { printAll() } }
}
