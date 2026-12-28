import struct SwiftUI.CGAffineTransform
import Foundation
@_spi(Resources) import CoreGraphics

/// Writes a recipe as an SVG picture, whose filters the browser runs when it is shown.
struct Drawing {
    /// What is drawn, with the surroundings that a blur needs.
    let room: CGRect
    private var definitions = "", count = 0

    /// The part of the recipe inside the rectangle.
    static func picture(_ recipe: Recipe, in rect: CGRect) -> Data {
        let reach = min(recipe.reach, 2000).rounded(.up)
        var drawing = Drawing(room: CGRect(x: -reach, y: -reach, width: rect.width + 2 * reach, height: rect.height + 2 * reach))
        let shape = drawing.draw(recipe, CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -rect.minX, ty: rect.maxY))
        return Data(drawing.document(shape, CGRect(x: 0, y: 0, width: rect.width, height: rect.height)).utf8)
    }
    private init(room: CGRect) { self.room = room }

    private func document(_ shape: String, _ area: CGRect) -> String {
        "<svg data-vphone=\"drawing\" xmlns=\"http://www.w3.org/2000/svg\" width=\"\(text(area.width))\" height=\"\(text(area.height))\" "
            + "viewBox=\"\(text(area.minX)) \(text(area.minY)) \(text(area.width)) \(text(area.height))\"><defs>\(definitions)</defs>\(shape)</svg>"
    }
    private mutating func define(_ element: (String) -> String) -> String {
        count += 1
        let name = "c\(count)"
        definitions += element(name)
        return name
    }
    private var place: String { "x=\"\(text(room.minX))\" y=\"\(text(room.minY))\" width=\"\(text(room.width))\" height=\"\(text(room.height))\"" }

    private mutating func filtered(_ shape: String, _ work: String) -> String {
        let place = place
        let name = define { "<filter id=\"\($0)\" filterUnits=\"userSpaceOnUse\" \(place) color-interpolation-filters=\"linearRGB\">\(work)</filter>" }
        return "<g filter=\"url(#\(name))\">\(shape)</g>"
    }
    private mutating func clipped(_ shape: String, to rect: CGRect, _ matrix: CGAffineTransform) -> String {
        let corners = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]
        let path = corners.map { $0.applying(matrix) }.map { "\(text($0.x)) \(text($0.y))" }.joined(separator: "L")
        let name = define { "<clipPath id=\"\($0)\"><path d=\"M\(path)Z\"/></clipPath>" }
        return "<g clip-path=\"url(#\(name))\">\(shape)</g>"
    }
    /// Another picture as a filter sees it.
    private func other(_ recipe: Recipe, _ matrix: CGAffineTransform, as name: String) -> String {
        var drawing = Drawing(room: room)
        let shape = drawing.draw(recipe, matrix), file = Data(drawing.document(shape, room).utf8).base64EncodedString()
        return "<feImage \(place) preserveAspectRatio=\"none\" href=\"data:image/svg+xml;base64,\(file)\" result=\"\(name)\"/>"
    }

    /// The matrix leads from the recipe's pixels to the picture's.
    private mutating func draw(_ recipe: Recipe, _ matrix: CGAffineTransform) -> String {
        switch recipe {
        case .empty: return ""
        case .average:
            guard let color = recipe.sampler?(.zero) else { return "" }
            return clipped("<rect \(place) \(paint("fill", color))/>", to: recipe.extent, matrix)
        case .picture(let picture):
            let kind = picture.data.first == 0x89 ? "png" : picture.data.first == 0xff ? "jpeg" : "svg+xml"
            return image(picture.data, kind, picture.width, picture.height, matrix)
        case .pixels(let bitmap): return image(bitmap.png, "png", bitmap.width, bitmap.height, matrix, isSharp: bitmap.isSharp)
        case .color(let color): return "<rect \(place) \(paint("fill", color.light))/>"
        case .linear(let start, let end, let colors):
            return gradient("linearGradient", "x1=\"\(text(start.x))\" y1=\"\(text(start.y))\" x2=\"\(text(end.x))\" y2=\"\(text(end.y))\"", colors, matrix)
        case .radial(let center, let small, let large, let colors):
            let isTurned = small > large, middle = "=\"\(text(center.x))\"", height = "=\"\(text(center.y))\""
            return gradient("radialGradient", "cx\(middle) cy\(height) fx\(middle) fy\(height) fr=\"\(text(min(small, large)))\" r=\"\(text(max(small, large)))\"",
                            isTurned ? colors.reversed() : colors, matrix)
        case .steps(let steps, let input):
            var number = 0
            let shape = draw(input, matrix)
            return filtered(shape, work(steps, from: "SourceGraphic", &number).0)
        case .blur(let sigma, let input):
            let scale = abs(matrix.a * matrix.d - matrix.b * matrix.c).squareRoot(), shape = draw(input, matrix)
            return filtered(shape, "<feGaussianBlur stdDeviation=\"\(text(sigma * scale))\"/>")
        case .blend(let blend, let top, let bottom):
            let shape = draw(top, matrix), join = switch blend {
            case .over, .atop, .in, .out: "<feComposite in=\"SourceGraphic\" in2=\"b\" operator=\"\(blend.rawValue)\"/>"
            case .plus: "<feComposite in=\"SourceGraphic\" in2=\"b\" operator=\"arithmetic\" k2=\"1\" k3=\"1\"/>"
            default: "<feBlend in=\"SourceGraphic\" in2=\"b\" mode=\"\(blend.rawValue)\"/>"
            }
            return filtered(shape + anchor, other(bottom, matrix, as: "b") + join)
        case .masked(let top, let bottom, let mask, let isAlpha):
            let shape = draw(top, matrix)
            return filtered(shape + anchor, other(bottom, matrix, as: "b") + other(mask, matrix, as: "m")
                + (isAlpha ? "" : "<feColorMatrix in=\"m\" values=\"0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 1 0 0 0\" result=\"m\"/>")
                + "<feComposite in=\"SourceGraphic\" in2=\"m\" operator=\"in\" result=\"t\"/><feComposite in=\"b\" in2=\"m\" operator=\"out\" result=\"u\"/>"
                + "<feComposite in=\"t\" in2=\"u\" operator=\"arithmetic\" k2=\"1\" k3=\"1\"/>")
        case .transform(let change, let input): return draw(input, change.concatenating(matrix))
        case .crop(let rect, let input):
            let shape = draw(input, matrix)
            return rect.isFinite ? clipped(shape, to: rect, matrix) : shape
        case .clamped(let input):
            let area = input.extent, shape = draw(input, matrix)
            guard area.isFinite, area.width >= 1, area.height >= 1 else { return shape }
            let far = room.applying(matrix.inverted()).union(area), name = define { "<g id=\"\($0)\">\(shape)</g>" }
            let columns = [(area.minX, 1, far.minX, area.minX), (area.minX, area.width, area.minX, area.maxX), (area.maxX - 1, 1, area.maxX, far.maxX)]
            let rows = [(area.minY, 1, far.minY, area.minY), (area.minY, area.height, area.minY, area.maxY), (area.maxY - 1, 1, area.maxY, far.maxY)]
            var result = ""
            for column in columns where column.3 > column.2 {
                for row in rows where row.3 > row.2 {
                    let (sx, sy) = ((column.3 - column.2) / column.1, (row.3 - row.2) / row.1)
                    let stretch = CGAffineTransform(a: sx, b: 0, c: 0, d: sy, tx: column.2 - column.0 * sx, ty: row.2 - row.0 * sy)
                    let use = "<use href=\"#\(name)\"\(placing(matrix.inverted().concatenating(stretch).concatenating(matrix)))/>"
                    result += clipped(use, to: CGRect(x: column.2, y: row.2, width: column.3 - column.2, height: row.3 - row.2), matrix)
                }
            }
            return result
        }
    }
    /// A filter does nothing around an empty drawing.
    private var anchor: String { "<rect \(place) fill=\"none\"/>" }

    private func work(_ steps: [Step], from start: String, _ number: inout Int) -> (String, String) {
        var result = "", last = start
        for step in steps {
            let input = last
            func next() -> String { number += 1; last = "s\(number)"; return last }
            switch step {
            case .matrix(let matrix):
                result += "<feColorMatrix in=\"\(input)\" values=\"\(matrix.values.map(text).joined(separator: " "))\" result=\"\(next())\"/>"
            case .gamma(let power):
                result += "<feComponentTransfer in=\"\(input)\" result=\"\(next())\">" + "RGB".map { "<feFunc\($0) type=\"gamma\" exponent=\"\(text(power))\"/>" }.joined() + "</feComponentTransfer>"
            case .curves(let curves):
                result += "<feComponentTransfer in=\"\(input)\" result=\"\(next())\">"
                    + zip("RGB", curves).map { "<feFunc\($0) type=\"table\" tableValues=\"\($1.map(text).joined(separator: " "))\"/>" }.joined() + "</feComponentTransfer>"
            case .part(let share, let steps):
                let (inside, end) = work(steps, from: input, &number)
                result += inside + "<feComposite in=\"\(end)\" in2=\"\(input)\" operator=\"arithmetic\" k2=\"\(text(share))\" k3=\"\(text(1 - share))\" result=\"\(next())\"/>"
            }
        }
        return (result, last)
    }

    private func image(_ data: Data, _ kind: String, _ width: Int, _ height: Int, _ matrix: CGAffineTransform, isSharp: Bool = false) -> String {
        let upright = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(height)).concatenating(matrix)
        return "<image width=\"\(width)\" height=\"\(height)\" preserveAspectRatio=\"none\"\(isSharp ? " style=\"image-rendering:pixelated\"" : "")\(placing(upright)) "
            + "href=\"data:image/\(kind);base64,\(data.base64EncodedString())\"/>"
    }
    /// SVG mixes the colors of a gradient in sRGB, so it gets enough of those in linear light.
    private mutating func gradient(_ kind: String, _ line: String, _ colors: [SIMD4<Double>], _ matrix: CGAffineTransform) -> String {
        let stops = (0...16).map { "<stop offset=\"\(text(Double($0) / 16))\" \(paint("stop", colors.mixed(Double($0) / 16)))/>" }.joined()
        let turn = placing(matrix, as: "gradientTransform")
        let name = define { "<\(kind) id=\"\($0)\" gradientUnits=\"userSpaceOnUse\" \(line)\(turn)>\(stops)</\(kind)>" }
        return "<rect \(place) fill=\"url(#\(name))\"/>"
    }
    private func placing(_ m: CGAffineTransform, as name: String = "transform") -> String {
        m == .identity ? "" : " \(name)=\"matrix(\([m.a, m.b, m.c, m.d, m.tx, m.ty].map(text).joined(separator: " ")))\""
    }
    private func paint(_ name: String, _ color: SIMD4<Double>) -> String {
        let parts = (0..<3).map { text(encoded(min(max(color[$0], 0), 1)) * 255) }.joined(separator: " ")
        return "\(name == "stop" ? "stop-color" : name)=\"rgb(\(parts))\"" + (color[3] < 1 ? " \(name)-opacity=\"\(text(color[3]))\"" : "")
    }
}

func text(_ value: Double) -> String {
    guard value.isFinite else { return "0" }
    let short = (value * 1_000_000).rounded() / 1_000_000
    return short == short.rounded() && abs(short) < 1e15 ? "\(Int(short))" : "\(short)"
}
func text(_ value: CGFloat) -> String { text(Double(value)) }

extension Recipe {
    /// How far a color may come from.
    var reach: Double {
        switch self {
        case .blur(let sigma, let input): 3 * sigma + input.reach
        case .steps(_, let input), .crop(_, let input), .clamped(let input), .average(_, let input): input.reach
        case .blend(_, let top, let bottom): max(top.reach, bottom.reach)
        case .masked(let top, let bottom, let mask, _): max(top.reach, bottom.reach, mask.reach)
        case .transform(let m, let input): input.reach * max(hypot(m.a, m.b), hypot(m.c, m.d))
        default: 0
        }
    }
}
