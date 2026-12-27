import SwiftUI

let red = Color(red: 1, green: 0, blue: 0)
let green = Color(red: 0, green: 1, blue: 0)
let blue = Color(red: 0, green: 0, blue: 1)

let names = [
    "down",
    "across",
    "diagonal",
    "partway",
    "backwards",
    "stops",
    "stops in a gradient",
    "to clear",
    "to translucent",
    "black to clear",
    "one color",
    "same points",
    "radial",
    "radial start",
    "elliptical",
    "angular",
    "angular part",
    "in a circle",
    "short style",
    "bare gradient",
    "stroke",
    "background",
    "opacity",
    "foreground",
]

struct Sample: View {
    let name: String
    var body: some View {
        switch name {
        case "down":
            LinearGradient(colors: [red, blue], startPoint: .top, endPoint: .bottom)
        case "across":
            LinearGradient(gradient: Gradient(colors: [red, green, blue]), startPoint: .leading, endPoint: .trailing)
        case "diagonal":
            LinearGradient(colors: [red, blue], startPoint: .topLeading, endPoint: .bottomTrailing).frame(width: 100, height: 50)
        case "partway":
            LinearGradient(colors: [red, blue], startPoint: UnitPoint(x: 0.25, y: 0), endPoint: UnitPoint(x: 0.75, y: 0))
        case "backwards":
            LinearGradient(colors: [red, blue], startPoint: .bottom, endPoint: .top)
        case "stops":
            LinearGradient(stops: [.init(color: red, location: 0.2), .init(color: green, location: 0.2), .init(color: blue, location: 0.8)], startPoint: .leading, endPoint: .trailing)
        case "stops in a gradient":
            LinearGradient(gradient: Gradient(stops: [.init(color: red, location: 0.5), .init(color: blue, location: 1)]), startPoint: .leading, endPoint: .trailing)
        case "to clear":
            LinearGradient(colors: [red, .clear], startPoint: .leading, endPoint: .trailing)
        case "to translucent":
            LinearGradient(colors: [red, blue.opacity(0)], startPoint: .leading, endPoint: .trailing)
        case "black to clear":
            LinearGradient(colors: [.black.opacity(0.8), .clear], startPoint: .bottom, endPoint: .top)
        case "one color":
            LinearGradient(colors: [red], startPoint: .leading, endPoint: .trailing)
        case "same points":
            LinearGradient(colors: [red, blue], startPoint: .top, endPoint: .top)
        case "radial":
            RadialGradient(colors: [red, blue], center: .center, startRadius: 0, endRadius: 50)
        case "radial start":
            RadialGradient(gradient: Gradient(colors: [red, blue]), center: .topLeading, startRadius: 20, endRadius: 80)
        case "elliptical":
            EllipticalGradient(colors: [red, blue]).frame(width: 100, height: 50)
        case "angular":
            AngularGradient(colors: [red, blue], center: .center)
        case "angular part":
            AngularGradient(gradient: Gradient(colors: [red, blue]), center: .center, startAngle: .degrees(0), endAngle: .degrees(180))
        case "in a circle":
            Circle().fill(LinearGradient(colors: [red, blue], startPoint: .top, endPoint: .bottom)).frame(width: 60, height: 60)
        case "short style":
            Circle().fill(.linearGradient(colors: [red, blue], startPoint: .top, endPoint: .bottom))
        case "bare gradient":
            Rectangle().fill(Gradient(colors: [red, blue]))
        case "stroke":
            Rectangle().stroke(LinearGradient(colors: [red, blue], startPoint: .top, endPoint: .bottom), lineWidth: 20).frame(width: 60, height: 60)
        case "background":
            Color.clear.frame(width: 60, height: 60).background(LinearGradient(colors: [red, blue], startPoint: .leading, endPoint: .trailing))
        case "opacity":
            LinearGradient(colors: [red, blue], startPoint: .leading, endPoint: .trailing).opacity(0.5)
        case "foreground":
            VStack(spacing: 0) { Rectangle(); Rectangle().padding(.horizontal, 20) }.foregroundStyle(LinearGradient(colors: [red, blue], startPoint: .top, endPoint: .bottom))
        default: Color.clear
        }
    }
}
