import SwiftUI

let red = Color(red: 1, green: 0, blue: 0)
let green = Color(red: 0, green: 1, blue: 0)
let blue = Color(red: 0, green: 0, blue: 1)

let names = [
    "lines filled",
    "lines without a fill call",
    "lines stroked open",
    "lines stroked closed",
    "line after closing",
    "line without a move",
    "add lines",
    "curves",
    "arc not clockwise",
    "arc clockwise",
    "arc past a full turn",
    "arc full turn",
    "arc full turn clockwise",
    "arc backwards",
    "arc after a move",
    "relative arc",
    "arc between tangents",
    "rect and ellipse",
    "even odd",
    "hole by direction",
    "rounded rect",
    "ellipse in",
    "rounded in",
    "add path moved",
    "applying",
    "offset by",
    "trimmed path",
    "trim",
    "trim ellipse",
    "stroked path",
    "outside its frame",
    "gradient over the path",
    "gradient on a small path",
    "path of a shape",
    "path as a clip",
    "custom shape",
    "custom shape stroked",
    "custom shape without fill",
    "custom shape trimmed",
    "custom shape as a clip",
    "custom insettable shape",
    "custom shape in a background",
    "custom shape scaled",
    "custom shape turned",
    "custom shape offset",
    "any shape",
]

struct Wedge: Shape {
    let part: Double
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * part, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

struct Slab: InsettableShape {
    var inset: CGFloat = 0
    func path(in rect: CGRect) -> Path { Path(rect.insetBy(dx: inset, dy: inset)) }
    func inset(by amount: CGFloat) -> Slab { Slab(inset: inset + amount) }
}

struct Sample: View {
    let name: String
    var body: some View {
        switch name {
        case "lines filled":
            Path { p in p.move(to: CGPoint(x: 50, y: 10)); p.addLine(to: CGPoint(x: 90, y: 90)); p.addLine(to: CGPoint(x: 10, y: 90)) }.fill(red)
        case "lines without a fill call":
            Path { p in p.move(to: CGPoint(x: 50, y: 10)); p.addLine(to: CGPoint(x: 90, y: 90)); p.addLine(to: CGPoint(x: 10, y: 90)) }
        case "lines stroked open":
            Path { p in p.move(to: CGPoint(x: 50, y: 10)); p.addLine(to: CGPoint(x: 90, y: 90)); p.addLine(to: CGPoint(x: 10, y: 90)) }.stroke(red, lineWidth: 10)
        case "lines stroked closed":
            Path { p in p.move(to: CGPoint(x: 50, y: 10)); p.addLine(to: CGPoint(x: 90, y: 90)); p.addLine(to: CGPoint(x: 10, y: 90)); p.closeSubpath() }.stroke(red, lineWidth: 10)
        case "line after closing":
            Path { p in p.move(to: CGPoint(x: 50, y: 10)); p.addLine(to: CGPoint(x: 90, y: 90)); p.addLine(to: CGPoint(x: 10, y: 90)); p.closeSubpath(); p.addLine(to: CGPoint(x: 50, y: 70)) }.stroke(red, lineWidth: 10)
        case "line without a move":
            Path { p in p.addLine(to: CGPoint(x: 90, y: 90)); p.addLine(to: CGPoint(x: 10, y: 90)) }.stroke(red, lineWidth: 10)
        case "add lines":
            Path { p in p.addLines([CGPoint(x: 10, y: 20), CGPoint(x: 90, y: 20), CGPoint(x: 50, y: 80)]) }.fill(red)
        case "curves":
            Path { p in p.move(to: CGPoint(x: 10, y: 50)); p.addQuadCurve(to: CGPoint(x: 50, y: 50), control: CGPoint(x: 30, y: 0)); p.addCurve(to: CGPoint(x: 90, y: 50), control1: CGPoint(x: 50, y: 100), control2: CGPoint(x: 90, y: 100)) }.stroke(red, lineWidth: 10)
        case "arc not clockwise":
            Path { p in p.addArc(center: CGPoint(x: 50, y: 50), radius: 30, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false) }.stroke(red, lineWidth: 10)
        case "arc clockwise":
            Path { p in p.addArc(center: CGPoint(x: 50, y: 50), radius: 30, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: true) }.stroke(red, lineWidth: 10)
        case "arc past a full turn":
            Path { p in p.addArc(center: CGPoint(x: 50, y: 50), radius: 30, startAngle: .degrees(0), endAngle: .degrees(450), clockwise: false) }.stroke(red, lineWidth: 10)
        case "arc full turn":
            Path { p in p.addArc(center: CGPoint(x: 50, y: 50), radius: 30, startAngle: .degrees(0), endAngle: .degrees(360), clockwise: false) }.fill(red)
        case "arc full turn clockwise":
            Path { p in p.addArc(center: CGPoint(x: 50, y: 50), radius: 30, startAngle: .degrees(0), endAngle: .degrees(360), clockwise: true) }.stroke(red, lineWidth: 10)
        case "arc backwards":
            Path { p in p.addArc(center: CGPoint(x: 50, y: 50), radius: 30, startAngle: .degrees(90), endAngle: .degrees(-90), clockwise: false) }.stroke(red, lineWidth: 10)
        case "arc after a move":
            Path { p in p.move(to: CGPoint(x: 50, y: 50)); p.addArc(center: CGPoint(x: 50, y: 50), radius: 30, startAngle: .degrees(-90), endAngle: .degrees(30), clockwise: false); p.closeSubpath() }.fill(red)
        case "relative arc":
            Path { p in p.addRelativeArc(center: CGPoint(x: 50, y: 50), radius: 30, startAngle: .degrees(0), delta: .degrees(-120)) }.stroke(red, lineWidth: 10)
        case "arc between tangents":
            Path { p in p.move(to: CGPoint(x: 10, y: 10)); p.addArc(tangent1End: CGPoint(x: 90, y: 10), tangent2End: CGPoint(x: 90, y: 90), radius: 30); p.addLine(to: CGPoint(x: 90, y: 90)) }.stroke(red, lineWidth: 10)
        case "rect and ellipse":
            Path { p in p.addRect(CGRect(x: 20, y: 20, width: 60, height: 40)); p.addEllipse(in: CGRect(x: 40, y: 50, width: 40, height: 40)) }.fill(red)
        case "even odd":
            Path { p in p.addRect(CGRect(x: 20, y: 20, width: 60, height: 40)); p.addEllipse(in: CGRect(x: 40, y: 30, width: 40, height: 40)) }.fill(red, style: FillStyle(eoFill: true))
        case "hole by direction":
            Path { p in p.addArc(center: CGPoint(x: 50, y: 50), radius: 30, startAngle: .degrees(0), endAngle: .degrees(360), clockwise: false); p.addArc(center: CGPoint(x: 50, y: 50), radius: 15, startAngle: .degrees(0), endAngle: .degrees(360), clockwise: true) }.fill(red)
        case "rounded rect":
            Path { p in p.addRoundedRect(in: CGRect(x: 20, y: 20, width: 60, height: 40), cornerSize: CGSize(width: 15, height: 15)) }.fill(red)
        case "ellipse in":
            Path(ellipseIn: CGRect(x: 20, y: 20, width: 60, height: 40)).fill(red)
        case "rounded in":
            Path(roundedRect: CGRect(x: 20, y: 20, width: 60, height: 40), cornerRadius: 15).fill(red)
        case "add path moved":
            Path { p in p.addPath(Path(CGRect(x: 20, y: 20, width: 60, height: 40)), transform: CGAffineTransform(translationX: 10, y: 20)) }.fill(red)
        case "applying":
            Path(CGRect(x: 20, y: 20, width: 60, height: 40)).applying(CGAffineTransform(scaleX: 0.5, y: 1.5)).fill(red)
        case "offset by":
            Path(CGRect(x: 20, y: 20, width: 60, height: 40)).offsetBy(dx: 10, dy: 20).fill(red)
        case "trimmed path":
            Path(CGRect(x: 20, y: 20, width: 60, height: 40)).trimmedPath(from: 0.25, to: 0.6).stroke(red, lineWidth: 10)
        case "trim":
            Path(CGRect(x: 20, y: 20, width: 60, height: 40)).trim(from: 0, to: 0.5).stroke(red, lineWidth: 10)
        case "trim ellipse":
            Path(ellipseIn: CGRect(x: 20, y: 20, width: 60, height: 40)).trim(from: 0, to: 0.25).stroke(red, lineWidth: 10)
        case "stroked path":
            Path(CGRect(x: 20, y: 20, width: 60, height: 40)).strokedPath(StrokeStyle(lineWidth: 10, dash: [20, 10])).fill(red)
        case "outside its frame":
            Path(CGRect(x: 10, y: 10, width: 80, height: 40)).fill(red).frame(width: 40, height: 40)
        case "gradient over the path":
            Path { p in p.move(to: CGPoint(x: 50, y: 10)); p.addLine(to: CGPoint(x: 90, y: 90)); p.addLine(to: CGPoint(x: 10, y: 90)) }.fill(LinearGradient(colors: [red, blue], startPoint: .top, endPoint: .bottom))
        case "gradient on a small path":
            Path(CGRect(x: 20, y: 20, width: 60, height: 40)).fill(LinearGradient(colors: [red, blue], startPoint: .leading, endPoint: .trailing))
        case "path of a shape":
            Circle().path(in: CGRect(x: 20, y: 20, width: 60, height: 40)).fill(red)
        case "path as a clip":
            red.clipShape(Path { p in p.move(to: CGPoint(x: 50, y: 10)); p.addLine(to: CGPoint(x: 90, y: 90)); p.addLine(to: CGPoint(x: 10, y: 90)) })
        case "custom shape":
            Wedge(part: 0.5).fill(red).frame(width: 80, height: 60)
        case "custom shape stroked":
            Wedge(part: 0.5).stroke(red, lineWidth: 10).frame(width: 60, height: 80)
        case "custom shape without fill":
            Wedge(part: 1).foregroundStyle(red).padding(20)
        case "custom shape trimmed":
            Wedge(part: 1).trim(from: 0, to: 0.5).stroke(red, lineWidth: 10).frame(width: 60, height: 60)
        case "custom shape as a clip":
            red.frame(width: 80, height: 60).clipShape(Wedge(part: 0.5))
        case "custom insettable shape":
            Slab().strokeBorder(red, lineWidth: 10).frame(width: 80, height: 60)
        case "custom shape in a background":
            Color.clear.frame(width: 60, height: 40).background(red, in: Wedge(part: 1))
        case "custom shape scaled":
            Wedge(part: 1).scale(0.5).fill(red).frame(width: 80, height: 80)
        case "custom shape turned":
            Wedge(part: 1).rotation(.degrees(90)).fill(red).frame(width: 80, height: 40)
        case "custom shape offset":
            Wedge(part: 1).offset(x: 10, y: 20).fill(red).frame(width: 40, height: 40)
        case "any shape":
            AnyShape(Wedge(part: 1)).fill(red).frame(width: 60, height: 40)
        default: Color.clear
        }
    }
}
