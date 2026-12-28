import SwiftUI

let red = Color(red: 1, green: 0, blue: 0)
let green = Color(red: 0, green: 1, blue: 0)
let blue = Color(red: 0, green: 0, blue: 1)

let names = [
    "fill",
    "stroke",
    "stroke style",
    "uses the size",
    "order",
    "outside is cut",
    "opacity",
    "translate",
    "scale then translate",
    "rotate",
    "concatenate",
    "copy keeps the first",
    "clip",
    "clip outside",
    "layer",
    "linear gradient",
    "radial gradient",
    "style shading",
    "foreground shading",
    "symbol",
    "symbol at a corner",
    "shadow",
    "blur",
    "blend",
    "even odd",
    "beside a color",
]

struct Sample: View {
    let name: String
    var body: some View {
        switch name {
        case "fill":
            Canvas { context, size in context.fill(Path(CGRect(x: 20, y: 20, width: 60, height: 40)), with: .color(red)) }
        case "stroke":
            Canvas { context, size in context.stroke(Path(ellipseIn: CGRect(x: 20, y: 20, width: 60, height: 40)), with: .color(red), lineWidth: 10) }
        case "stroke style":
            Canvas { context, size in context.stroke(Path(CGRect(x: 20, y: 20, width: 60, height: 40)), with: .color(red), style: StrokeStyle(lineWidth: 10, dash: [20, 10])) }
        case "uses the size":
            Canvas { context, size in context.fill(Path(ellipseIn: CGRect(origin: .zero, size: size)), with: .color(red)) }.frame(width: 80, height: 40)
        case "order":
            Canvas { context, size in context.fill(Path(CGRect(x: 20, y: 20, width: 60, height: 40)), with: .color(red)); context.fill(Path(CGRect(x: 40, y: 40, width: 50, height: 50)), with: .color(blue)) }
        case "outside is cut":
            Canvas { context, size in context.fill(Path(CGRect(x: -20, y: -20, width: 100, height: 40)), with: .color(red)) }.frame(width: 60, height: 60)
        case "opacity":
            Canvas { context, size in context.opacity = 0.5; context.fill(Path(CGRect(x: 20, y: 20, width: 60, height: 40)), with: .color(red)) }
        case "translate":
            Canvas { context, size in context.translateBy(x: 10, y: 30); context.fill(Path(CGRect(x: 20, y: 20, width: 60, height: 40)), with: .color(red)) }
        case "scale then translate":
            Canvas { context, size in context.scaleBy(x: 0.5, y: 0.5); context.translateBy(x: 40, y: 40); context.fill(Path(CGRect(x: 20, y: 20, width: 60, height: 40)), with: .color(red)) }
        case "rotate":
            Canvas { context, size in context.translateBy(x: 50, y: 50); context.rotate(by: .degrees(45)); context.fill(Path(CGRect(x: -20, y: -20, width: 40, height: 40)), with: .color(red)) }
        case "concatenate":
            Canvas { context, size in context.concatenate(CGAffineTransform(translationX: 10, y: 30)); context.fill(Path(CGRect(x: 20, y: 20, width: 60, height: 40)), with: .color(red)) }
        case "copy keeps the first":
            Canvas { context, size in var copy = context; copy.translateBy(x: 10, y: 30); copy.opacity = 0.5; copy.fill(Path(CGRect(x: 20, y: 20, width: 60, height: 40)), with: .color(red)); context.fill(Path(CGRect(x: 0, y: 0, width: 20, height: 20)), with: .color(blue)) }
        case "clip":
            Canvas { context, size in context.clip(to: Path(ellipseIn: CGRect(x: 20, y: 20, width: 60, height: 40))); context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(red)) }
        case "clip outside":
            Canvas { context, size in context.clip(to: Path(ellipseIn: CGRect(x: 20, y: 20, width: 60, height: 40)), options: .inverse); context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(red)) }
        case "layer":
            Canvas { context, size in context.drawLayer { layer in layer.opacity = 0.5; layer.fill(Path(CGRect(x: 20, y: 20, width: 60, height: 40)), with: .color(red)); layer.fill(Path(CGRect(x: 40, y: 40, width: 50, height: 50)), with: .color(blue)) }; context.fill(Path(CGRect(x: 0, y: 0, width: 20, height: 20)), with: .color(red)) }
        case "linear gradient":
            Canvas { context, size in context.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(Gradient(colors: [red, blue]), startPoint: CGPoint(x: 20, y: 0), endPoint: CGPoint(x: 80, y: 0))) }
        case "radial gradient":
            Canvas { context, size in context.fill(Path(CGRect(origin: .zero, size: size)), with: .radialGradient(Gradient(colors: [red, blue]), center: CGPoint(x: 50, y: 50), startRadius: 10, endRadius: 50)) }
        case "style shading":
            Canvas { context, size in context.fill(Path(CGRect(x: 20, y: 20, width: 60, height: 40)), with: .style(red.opacity(0.5))) }
        case "foreground shading":
            Canvas { context, size in context.fill(Path(CGRect(x: 20, y: 20, width: 60, height: 40)), with: .foreground) }.foregroundStyle(red)
        case "symbol":
            Canvas { context, size in if let s = context.resolveSymbol(id: 1) { context.draw(s, at: CGPoint(x: 50, y: 50)); context.draw(s, in: CGRect(x: 0, y: 0, width: 40, height: 20)) } } symbols: { red.frame(width: 20, height: 20).tag(1) }
        case "symbol at a corner":
            Canvas { context, size in if let s = context.resolveSymbol(id: 1) { context.draw(s, at: .zero, anchor: .topLeading) } } symbols: { red.frame(width: 40, height: 20).tag(1) }
        case "shadow":
            Canvas { context, size in context.addFilter(.shadow(color: blue, radius: 0, x: 10, y: 10)); context.fill(Path(CGRect(x: 20, y: 20, width: 60, height: 40)), with: .color(red)) }
        case "blur":
            Canvas { context, size in context.addFilter(.blur(radius: 5)); context.fill(Path(CGRect(x: 20, y: 20, width: 60, height: 40)), with: .color(red)) }
        case "blend":
            Canvas { context, size in context.fill(Path(CGRect(x: 20, y: 20, width: 60, height: 40)), with: .color(red)); context.blendMode = .multiply; context.fill(Path(CGRect(x: 40, y: 40, width: 50, height: 50)), with: .color(green)) }
        case "even odd":
            Canvas { context, size in var p = Path(CGRect(x: 20, y: 20, width: 60, height: 40)); p.addRect(CGRect(x: 30, y: 30, width: 20, height: 20)); context.fill(p, with: .color(red), style: FillStyle(eoFill: true)) }
        case "beside a color":
            HStack(spacing: 0) { Canvas { context, size in context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(red)) }; blue }
        default: Color.clear
        }
    }
}
