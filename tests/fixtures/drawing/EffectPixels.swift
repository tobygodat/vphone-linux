import SwiftUI

let red = Color(red: 1, green: 0, blue: 0)
let green = Color(red: 0, green: 1, blue: 0)
let blue = Color(red: 0, green: 0, blue: 1)

let names = [
    "opacity",
    "opacity twice",
    "opacity of layers",
    "opacity of a group",
    "opacity above one",
    "overlay",
    "overlay fills",
    "overlay larger",
    "overlay two views",
    "overlay aligned",
    "overlay shape",
    "overlay in shape",
    "overlay after padding",
    "overlay over background",
    "shadow",
    "shadow color",
    "shadow sharp",
    "shadow small",
    "shadow of layers",
    "shadow of a row",
    "shadow under clear",
    "shadow then opacity",
    "shadow then clip",
    "shadow on fill style",
    "clip circle",
    "clip oblong circle",
    "clip rounded",
    "clip capsule",
    "clip rect",
    "clip larger content",
    "not clipped",
    "clip then offset",
    "offset then clip",
    "corner radius",
    "offset then background",
    "background then offset",
    "offset in a row",
    "scale",
    "scale anchor",
    "scale sides",
    "scale sides anchor",
    "scale mirrored",
    "scale then background",
    "rotate",
    "rotate slanted",
    "rotate anchor",
    "rotate then offset",
    "offset then rotate",
    "mask",
    "mask smaller",
    "mask translucent",
    "mask gradient",
    "blur",
    "position",
    "z index",
    "hidden",
    "border",
    "border style",
]

struct Sample: View {
    let name: String
    var body: some View {
        switch name {
        case "opacity":
            red.frame(width: 60, height: 60).opacity(0.5)
        case "opacity twice":
            red.opacity(0.5).frame(width: 60, height: 60).opacity(0.5)
        case "opacity of layers":
            ZStack { red.frame(width: 60, height: 60); blue.frame(width: 30, height: 30) }.opacity(0.5)
        case "opacity of a group":
            ZStack { Group { red.frame(width: 60, height: 60); blue.frame(width: 30, height: 30) }.opacity(0.5) }
        case "opacity above one":
            red.frame(width: 60, height: 60).opacity(3)
        case "overlay":
            red.frame(width: 60, height: 60).overlay(blue.frame(width: 20, height: 20), alignment: .topTrailing)
        case "overlay fills":
            red.frame(width: 60, height: 60).overlay(blue.opacity(0.5))
        case "overlay larger":
            red.frame(width: 40, height: 40).overlay(blue.frame(width: 80, height: 20), alignment: .leading)
        case "overlay two views":
            red.frame(width: 60, height: 60).overlay { blue.frame(width: 40, height: 40); green.frame(width: 20, height: 20) }
        case "overlay aligned":
            red.frame(width: 60, height: 60).overlay(alignment: .bottomLeading) { Circle().fill(blue).frame(width: 30, height: 30) }
        case "overlay shape":
            red.frame(width: 60, height: 60).overlay(Circle().stroke(blue, lineWidth: 10))
        case "overlay in shape":
            red.frame(width: 60, height: 60).overlay(blue, in: Circle())
        case "overlay after padding":
            red.frame(width: 40, height: 40).padding(20).overlay(blue.frame(width: 20, height: 20), alignment: .topLeading)
        case "overlay over background":
            red.frame(width: 40, height: 40).overlay(green.frame(width: 20, height: 60)).background(blue.frame(width: 60, height: 20))
        case "shadow":
            red.frame(width: 40, height: 40).shadow(radius: 10)
        case "shadow color":
            red.frame(width: 40, height: 40).shadow(color: blue, radius: 10, x: 10, y: 20)
        case "shadow sharp":
            red.frame(width: 40, height: 40).shadow(color: blue, radius: 0, x: 20, y: 10)
        case "shadow small":
            red.frame(width: 40, height: 40).shadow(color: blue, radius: 4, y: 10)
        case "shadow of layers":
            ZStack { red.frame(width: 60, height: 60); green.frame(width: 20, height: 20) }.shadow(color: blue, radius: 0, x: 15, y: 15)
        case "shadow of a row":
            HStack(spacing: 20) { red.frame(width: 20, height: 40); green.frame(width: 20, height: 40) }.shadow(color: blue, radius: 0, x: 20, y: 10)
        case "shadow under clear":
            red.opacity(0.5).frame(width: 40, height: 40).shadow(color: blue, radius: 0, x: 20, y: 20)
        case "shadow then opacity":
            red.frame(width: 40, height: 40).shadow(color: blue, radius: 0, x: 20, y: 20).opacity(0.5)
        case "shadow then clip":
            red.frame(width: 40, height: 40).padding(10).shadow(color: blue, radius: 0, x: 20, y: 20).clipped()
        case "shadow on fill style":
            Rectangle().fill(red.shadow(.drop(color: blue, radius: 0, x: 20, y: 20))).frame(width: 40, height: 40)
        case "clip circle":
            red.frame(width: 60, height: 60).clipShape(Circle())
        case "clip oblong circle":
            red.frame(width: 80, height: 40).clipShape(Circle())
        case "clip rounded":
            red.frame(width: 80, height: 60).clipShape(RoundedRectangle(cornerRadius: 25))
        case "clip capsule":
            red.frame(width: 80, height: 40).clipShape(Capsule())
        case "clip rect":
            red.frame(width: 80, height: 60).clipShape(.rect(cornerRadius: 25))
        case "clip larger content":
            red.frame(width: 90, height: 90).frame(width: 40, height: 60).clipped()
        case "not clipped":
            red.frame(width: 90, height: 90).frame(width: 40, height: 60)
        case "clip then offset":
            red.frame(width: 40, height: 40).clipped().offset(x: 20)
        case "offset then clip":
            red.frame(width: 40, height: 40).offset(x: 20).clipped()
        case "corner radius":
            red.frame(width: 80, height: 60).cornerRadius(25)
        case "offset then background":
            red.frame(width: 40, height: 40).offset(x: 20, y: 10).background(blue)
        case "background then offset":
            red.frame(width: 20, height: 20).padding(10).background(blue).offset(CGSize(width: -20, height: 10))
        case "offset in a row":
            HStack(spacing: 0) { red.frame(width: 20, height: 20).offset(y: 30); green.frame(width: 20, height: 20) }
        case "scale":
            red.frame(width: 40, height: 40).scaleEffect(1.5)
        case "scale anchor":
            red.frame(width: 40, height: 40).scaleEffect(0.5, anchor: .topLeading)
        case "scale sides":
            red.frame(width: 40, height: 40).scaleEffect(x: 2, y: 0.5)
        case "scale sides anchor":
            red.frame(width: 40, height: 40).scaleEffect(x: 0.5, y: 1, anchor: .trailing)
        case "scale mirrored":
            HStack(spacing: 0) { red; blue }.frame(width: 60, height: 40).scaleEffect(x: -1, y: 1)
        case "scale then background":
            red.frame(width: 40, height: 40).scaleEffect(1.5).background(blue.frame(width: 80, height: 20))
        case "rotate":
            red.frame(width: 60, height: 20).rotationEffect(.degrees(90))
        case "rotate slanted":
            red.frame(width: 60, height: 60).rotationEffect(.degrees(45))
        case "rotate anchor":
            red.frame(width: 40, height: 20).rotationEffect(.radians(.pi / 2), anchor: .bottomLeading)
        case "rotate then offset":
            red.frame(width: 40, height: 20).rotationEffect(.degrees(90)).offset(x: 20)
        case "offset then rotate":
            red.frame(width: 40, height: 20).offset(x: 20).rotationEffect(.degrees(90))
        case "mask":
            red.frame(width: 60, height: 60).mask(Circle())
        case "mask smaller":
            red.frame(width: 60, height: 60).mask(alignment: .topLeading) { Rectangle().frame(width: 30, height: 20) }
        case "mask translucent":
            red.frame(width: 60, height: 60).mask { HStack(spacing: 0) { blue; blue.opacity(0.5); Color.clear } }
        case "mask gradient":
            red.mask(LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing))
        case "blur":
            red.frame(width: 60, height: 60).blur(radius: 10)
        case "position":
            red.frame(width: 20, height: 20).position(x: 30, y: 70)
        case "z index":
            ZStack { red.frame(width: 60, height: 60).zIndex(1); blue.frame(width: 80, height: 30) }
        case "hidden":
            HStack(spacing: 0) { red.frame(width: 20, height: 20).hidden(); green.frame(width: 20, height: 20) }
        case "border":
            red.frame(width: 60, height: 60).border(blue, width: 10)
        case "border style":
            red.frame(width: 60, height: 60).border(LinearGradient(colors: [blue, green], startPoint: .top, endPoint: .bottom), width: 10)
        default: Color.clear
        }
    }
}
