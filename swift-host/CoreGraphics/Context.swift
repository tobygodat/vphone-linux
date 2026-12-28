import Foundation
@_spi(Resources) import SwiftUI

/// Keeps what is drawn as an SVG picture, which the host can show. There are no pixels, so nothing can read them.
public final class CGContext: @unchecked Sendable {
    private struct State {
        var matrix: CGAffineTransform
        var fill = CGColor.black, stroke = CGColor.black
        var width: CGFloat = 1, miter: CGFloat = 10, alpha: CGFloat = 1
        var cap = CGLineCap.butt, join = CGLineJoin.miter
        var dash: (phase: CGFloat, lengths: [CGFloat]) = (0, [])
        var blend = CGBlendMode.normal
        /// The filter that draws the shadow.
        var shadow: String?
        /// What limits the drawing, from the outside in.
        var clips: [String] = []
        var room: CGRect
    }

    public let width: Int
    public let height: Int
    public let colorSpace: CGColorSpace?
    public let bitmapInfo: CGBitmapInfo
    public var interpolationQuality = CGInterpolationQuality.default
    /// How many pixels a point has in a context that UIKit made. Its axes point down.
    @_spi(Resources) public let scale: CGFloat?

    private var state: State
    private var saved: [State] = []
    private var items: [String] = []
    private var layers: [(items: [String], state: State)] = []
    private var definitions = ""
    private var count = 0
    /// In pixels, because a later change of the matrix does not move what is there.
    private var line = CGMutablePath()

    private init(width: Int, height: Int, space: CGColorSpace?, info: CGBitmapInfo, scale: CGFloat?, matrix: CGAffineTransform) {
        (self.width, self.height, colorSpace, bitmapInfo, self.scale) = (width, height, space, info, scale)
        state = State(matrix: matrix, room: CGRect(x: 0, y: 0, width: width, height: height))
    }

    public convenience init?(
        data: UnsafeMutableRawPointer?, width: Int, height: Int, bitsPerComponent: Int, bytesPerRow: Int, space: CGColorSpace, bitmapInfo: UInt32
    ) {
        guard width > 0, height > 0 else { return nil }
        if data != nil { Self.reached("CGContext(data:)", "the drawing is kept as a picture, and nothing is written to the app's memory") }
        self.init(width: width, height: height, space: space, info: CGBitmapInfo(rawValue: bitmapInfo), scale: nil, matrix: .identity)
    }

    /// As UIKit makes them: from the top left, in points.
    @_spi(Resources) public convenience init?(bounds: CGRect, scale: CGFloat, isOpaque: Bool) {
        let width = Int((bounds.width * scale).rounded(.up)), height = Int((bounds.height * scale).rounded(.up))
        guard width > 0, height > 0 else { return nil }
        self.init(width: width, height: height, space: CGColorSpaceCreateDeviceRGB(), info: [], scale: scale,
                  matrix: CGAffineTransform(a: scale, b: 0, c: 0, d: -scale, tx: -bounds.minX * scale, ty: CGFloat(height) + bounds.minY * scale))
        if isOpaque { items.append(#"<rect width="\#(width)" height="\#(height)"/>"#) }
    }

    static func reached(_ call: String, _ note: String) {
        if Thread.isMainThread { MainActor.assumeIsolated { SideEffects.reached(call, note) } } else { DispatchQueue.main.async { SideEffects.reached(call, note) } }
    }

    /// The host has no pixels to show.
    public var data: UnsafeMutableRawPointer? {
        Self.reached("CGContext.data", "it is nil, because the host keeps drawings without pixels")
        return nil
    }
    public var bitsPerComponent: Int { 8 }
    public var bitsPerPixel: Int { 32 }
    public var bytesPerRow: Int { width * 4 }

    public func makeImage() -> CGImage? {
        let text = #"<svg data-vphone="drawing" xmlns="http://www.w3.org/2000/svg" width="\#(width)" height="\#(height)" viewBox="0 0 \#(width) \#(height)">"#
            + (definitions.isEmpty ? "" : "<defs>\(definitions)</defs>") + (layers.flatMap(\.items) + items).joined() + "</svg>"
        return CGImage(data: Data(text.utf8), width: width, height: height)
    }

    // MARK: State

    public func saveGState() { saved.append(state) }
    public func restoreGState() { if let last = saved.popLast() { state = last } }

    public var ctm: CGAffineTransform { state.matrix }
    public func concatenate(_ transform: CGAffineTransform) { state.matrix = transform.concatenating(state.matrix) }
    public func translateBy(x: CGFloat, y: CGFloat) { state.matrix = state.matrix.translatedBy(x: x, y: y) }
    public func scaleBy(x: CGFloat, y: CGFloat) { state.matrix = state.matrix.scaledBy(x: x, y: y) }
    public func rotate(by angle: CGFloat) { state.matrix = state.matrix.rotated(by: angle) }

    public func setFillColor(_ color: CGColor) { state.fill = color }
    public func setFillColor(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) { state.fill = CGColor(red: red, green: green, blue: blue, alpha: alpha) }
    public func setFillColor(gray: CGFloat, alpha: CGFloat) { state.fill = CGColor(gray: gray, alpha: alpha) }
    public func setStrokeColor(_ color: CGColor) { state.stroke = color }
    public func setStrokeColor(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) { state.stroke = CGColor(red: red, green: green, blue: blue, alpha: alpha) }
    public func setStrokeColor(gray: CGFloat, alpha: CGFloat) { state.stroke = CGColor(gray: gray, alpha: alpha) }
    public func setLineWidth(_ width: CGFloat) { state.width = width }
    public func setLineCap(_ cap: CGLineCap) { state.cap = cap }
    public func setLineJoin(_ join: CGLineJoin) { state.join = join }
    public func setMiterLimit(_ limit: CGFloat) { state.miter = limit }
    public func setLineDash(phase: CGFloat, lengths: [CGFloat]) { state.dash = (phase, lengths) }
    public func setAlpha(_ alpha: CGFloat) { state.alpha = alpha }
    public func setBlendMode(_ mode: CGBlendMode) { state.blend = mode }
    public func setFlatness(_ flatness: CGFloat) {}
    public func setShouldAntialias(_ antialias: Bool) {}
    public func setAllowsAntialiasing(_ antialias: Bool) {}

    public func setShadow(offset: CGSize, blur: CGFloat) { setShadow(offset: offset, blur: blur, color: CGColor(gray: 0, alpha: 1 / 3)) }
    /// The matrix does not move a shadow. Its blur is twice the deviation of SVG's.
    public func setShadow(offset: CGSize, blur: CGFloat, color: CGColor?) {
        guard let color, color.alpha > 0 else { state.shadow = nil; return }
        let scale = scale ?? 1, down = self.scale == nil ? -offset.height : offset.height * scale
        state.shadow = define { name in
            #"<filter id="\#(name)" filterUnits="userSpaceOnUse" x="\#(-width)" y="\#(-height)" width="\#(3 * width)" height="\#(3 * height)" color-interpolation-filters="sRGB">"#
                + #"<feDropShadow dx="\#(Self.text(offset.width * scale))" dy="\#(Self.text(down))" stdDeviation="\#(Self.text(max(0, blur) * scale / 2))" "#
                + "\(Self.paint("flood-color", "flood-opacity", color))/></filter>"
        }
    }

    // MARK: Paths

    public func beginPath() { line = CGMutablePath() }
    public func move(to point: CGPoint) { line.move(to: point, transform: state.matrix) }
    public func addLine(to point: CGPoint) { line.addLine(to: point, transform: state.matrix) }
    public func addLines(between points: [CGPoint]) { line.addLines(between: points, transform: state.matrix) }
    public func addCurve(to end: CGPoint, control1: CGPoint, control2: CGPoint) {
        line.addCurve(to: end, control1: control1, control2: control2, transform: state.matrix)
    }
    public func addQuadCurve(to end: CGPoint, control: CGPoint) { line.addQuadCurve(to: end, control: control, transform: state.matrix) }
    public func addArc(center: CGPoint, radius: CGFloat, startAngle: CGFloat, endAngle: CGFloat, clockwise: Bool) {
        line.addArc(center: center, radius: radius, startAngle: startAngle, endAngle: endAngle, clockwise: clockwise, transform: state.matrix)
    }
    public func addArc(tangent1End: CGPoint, tangent2End: CGPoint, radius: CGFloat) {
        line.addArc(tangent1End: tangent1End, tangent2End: tangent2End, radius: radius, transform: state.matrix)
    }
    public func addRect(_ rect: CGRect) { line.addRect(rect, transform: state.matrix) }
    public func addRects(_ rects: [CGRect]) { line.addRects(rects, transform: state.matrix) }
    public func addEllipse(in rect: CGRect) { line.addEllipse(in: rect, transform: state.matrix) }
    public func addPath(_ path: CGPath) { line.addPath(path, transform: state.matrix) }
    public func closePath() { line.closeSubpath() }

    public var isPathEmpty: Bool { line.isEmpty }
    public var path: CGPath? { line.isEmpty ? nil : userPath }
    public var currentPointOfPath: CGPoint { line.currentPoint.applying(state.matrix.inverted()) }
    public var boundingBoxOfPath: CGRect { line.isEmpty ? .null : userPath.boundingBox }
    private var userPath: CGPath {
        var back = state.matrix.inverted()
        return line.copy(using: &back)!
    }

    public func fillPath(using rule: CGPathFillRule = .winding) { drawPath(using: rule == .winding ? .fill : .eoFill) }
    public func strokePath() { drawPath(using: .stroke) }
    public func drawPath(using mode: CGPathDrawingMode) {
        let path = userPath
        beginPath()
        if mode != .stroke { fill(path, isEven: mode == .eoFill || mode == .eoFillStroke) }
        if mode != .fill && mode != .eoFill { stroke(path) }
    }

    public func fill(_ rect: CGRect) { fill(CGPath(rect: rect, transform: nil), isEven: false) }
    public func fill(_ rects: [CGRect]) { for rect in rects { fill(rect) } }
    public func fillEllipse(in rect: CGRect) { fill(CGPath(ellipseIn: rect, transform: nil), isEven: false) }
    public func stroke(_ rect: CGRect) { stroke(CGPath(rect: rect, transform: nil)) }
    public func stroke(_ rect: CGRect, width: CGFloat) {
        let old = state.width
        state.width = width
        stroke(rect)
        state.width = old
    }
    public func strokeEllipse(in rect: CGRect) { stroke(CGPath(ellipseIn: rect, transform: nil)) }
    public func strokeLineSegments(between points: [CGPoint]) {
        let path = CGMutablePath()
        for index in stride(from: 0, to: points.count - 1, by: 2) { path.addLines(between: [points[index], points[index + 1]]) }
        stroke(path)
    }
    /// Makes the rectangle transparent.
    public func clear(_ rect: CGRect) {
        let old = (state.blend, state.shadow, state.alpha)
        (state.blend, state.shadow, state.alpha) = (.clear, nil, 1)
        fill(rect)
        (state.blend, state.shadow, state.alpha) = old
    }

    private func fill(_ path: CGPath, isEven: Bool) {
        guard !path.isEmpty else { return }
        let rule = isEven ? #" fill-rule="evenodd""# : ""
        add(state.fill) { "<path d=\"\(Self.data(path))\"\(self.placing(self.state.matrix))\(rule) \(Self.paint("fill", "fill-opacity", $0))/>" }
    }
    private func stroke(_ path: CGPath) {
        guard !path.isEmpty, state.width > 0 else { return }
        var pen = " fill=\"none\" stroke-width=\"\(Self.text(state.width))\""
        if state.cap != .butt { pen += " stroke-linecap=\"\(state.cap)\"" }
        if state.join != .miter { pen += " stroke-linejoin=\"\(state.join)\"" }
        pen += " stroke-miterlimit=\"\(Self.text(max(1, state.miter)))\""
        if state.dash.lengths.contains(where: { $0 > 0 }) {
            pen += " stroke-dasharray=\"\(state.dash.lengths.map(Self.text).joined(separator: " "))\" stroke-dashoffset=\"\(Self.text(state.dash.phase))\""
        }
        add(state.stroke) { "<path d=\"\(Self.data(path))\"\(self.placing(self.state.matrix))\(pen) \(Self.paint("stroke", "stroke-opacity", $0))/>" }
    }

    // MARK: Clipping

    public func clip(using rule: CGPathFillRule = .winding) {
        let path = line
        beginPath()
        limit(to: path, isEven: rule == .evenOdd)
    }
    public func clip(to rect: CGRect) { clip(to: [rect]) }
    public func clip(to rects: [CGRect]) {
        let path = CGMutablePath()
        path.addRects(rects, transform: state.matrix)
        limit(to: path, isEven: false)
    }
    /// Only where the picture is not transparent.
    public func clip(to rect: CGRect, mask: CGImage) {
        let name = define { "<mask id=\"\($0)\"\(self.whole) style=\"mask-type:alpha\">\(self.element(mask, in: rect, isUpright: false))</mask>" }
        state.clips.append("mask=\"url(#\(name))\"")
        state.room = state.room.intersection(rect.applying(state.matrix))
    }
    public var boundingBoxOfClipPath: CGRect { state.room.isNull ? .null : state.room.applying(state.matrix.inverted()) }

    /// The path is in pixels.
    private func limit(to path: CGPath, isEven: Bool) {
        let rule = isEven ? #" clip-rule="evenodd""# : ""
        let name = define { "<clipPath id=\"\($0)\"><path d=\"\(Self.data(path))\"\(self.placing(.identity))\(rule)/></clipPath>" }
        state.clips.append("clip-path=\"url(#\(name))\"")
        state.room = state.room.intersection(path.boundingBoxOfPath)
    }

    // MARK: Gradients and pictures

    public func drawLinearGradient(_ gradient: CGGradient, start: CGPoint, end: CGPoint, options: CGGradientDrawingOptions) {
        let line = "x1=\"\(Self.text(start.x))\" y1=\"\(Self.text(start.y))\" x2=\"\(Self.text(end.x))\" y2=\"\(Self.text(end.y))\""
        draw(gradient.stops, "linearGradient", line, before: options.contains(.drawsBeforeStartLocation), after: options.contains(.drawsAfterEndLocation))
    }
    public func drawRadialGradient(
        _ gradient: CGGradient, startCenter: CGPoint, startRadius: CGFloat, endCenter: CGPoint, endRadius: CGFloat, options: CGGradientDrawingOptions
    ) {
        // SVG starts at the smaller circle.
        let isTurned = startRadius > endRadius
        let small = isTurned ? (endCenter, endRadius) : (startCenter, startRadius), large = isTurned ? (startCenter, startRadius) : (endCenter, endRadius)
        let circles = "fx=\"\(Self.text(small.0.x))\" fy=\"\(Self.text(small.0.y))\" fr=\"\(Self.text(small.1))\" "
            + "cx=\"\(Self.text(large.0.x))\" cy=\"\(Self.text(large.0.y))\" r=\"\(Self.text(large.1))\""
        let ends = (options.contains(.drawsBeforeStartLocation), options.contains(.drawsAfterEndLocation))
        draw(isTurned ? gradient.stops.reversed().map { ($0.color, 1 - $0.place) } : gradient.stops, "radialGradient", circles,
             before: isTurned ? ends.1 : ends.0, after: isTurned ? ends.0 : ends.1)
    }
    private func draw(_ stops: [(color: CGColor, place: Double)], _ kind: String, _ line: String, before: Bool, after: Bool) {
        let stops = stops.sorted { $0.place < $1.place }
        func stop(_ color: CGColor, _ place: Double) -> String { "<stop offset=\"\(Self.text(place))\" \(Self.paint("stop-color", "stop-opacity", color))/>" }
        let name = define { name in
            "<\(kind) id=\"\(name)\" gradientUnits=\"userSpaceOnUse\" \(line)\(self.placing(self.state.matrix, as: "gradientTransform"))>"
                + (before ? "" : stop(.clear, 0)) + stops.map { stop($0.color, $0.place) }.joined() + (after ? "" : stop(.clear, 1)) + "</\(kind)>"
        }
        add(nil) { _ in "<rect width=\"\(self.width)\" height=\"\(self.height)\" fill=\"url(#\(name))\"/>" }
    }

    public func draw(_ image: CGImage, in rect: CGRect) { add(nil) { _ in self.element(image, in: rect, isUpright: false) } }
    /// UIKit draws a picture from the top left.
    @_spi(Resources) public func drawUpright(_ image: CGImage, in rect: CGRect) { add(nil) { _ in self.element(image, in: rect, isUpright: true) } }

    /// UIKit draws a text from the start of its baseline. The picture can't use the host's font files, so every text is
    /// stretched to the width that was measured.
    @_spi(Resources) public func drawText(
        _ text: String, at start: CGPoint, width: CGFloat, size: CGFloat, weight: Int, isItalic: Bool, design: String, color: CGColor
    ) {
        guard width > 0, !text.allSatisfy(\.isWhitespace) else { return }
        let family = switch design {
        case "serif": "Liberation Serif, serif"
        case "monospaced": "Liberation Mono, monospace"
        case "rounded": "ui-rounded, Inter, sans-serif"
        default: "Inter, Liberation Sans, sans-serif"
        }
        let safe = text.reduce(into: "") { result, character in
            switch character {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            default: if character.unicodeScalars.allSatisfy({ $0.value >= 32 }) { result.append(character) } else { result += " " }
            }
        }
        let place = placing(CGAffineTransform(translationX: start.x, y: start.y).concatenating(state.matrix))
        add(color) { color in
            "<text\(place) xml:space=\"preserve\" font-family=\"\(family)\" font-size=\"\(Self.text(size))\" font-weight=\"\(weight)\"\(isItalic ? " font-style=\"italic\"" : "") "
                + "textLength=\"\(Self.text(width))\" lengthAdjust=\"spacingAndGlyphs\" \(Self.paint("fill", "fill-opacity", color))>\(safe)</text>"
        }
    }

    private func element(_ image: CGImage, in rect: CGRect, isUpright: Bool) -> String {
        let kind = switch image.data.first {
        case 0x89: "png"
        case 0xff: "jpeg"
        default: "svg+xml"
        }
        let size = "width=\"\(Self.text(rect.width))\" height=\"\(Self.text(rect.height))\" preserveAspectRatio=\"none\""
        let matrix = isUpright ? CGAffineTransform(translationX: rect.minX, y: rect.minY) : CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: rect.minX, ty: rect.maxY)
        return "<image \(size)\(placing(matrix.concatenating(state.matrix))) href=\"data:image/\(kind);base64,\(image.data.base64EncodedString())\"/>"
    }

    // MARK: Layers

    /// What follows is drawn as one picture, with the shadow, opacity and blending from before.
    public func beginTransparencyLayer(auxiliaryInfo: [String: Any]?) {
        saveGState()
        layers.append((items, state))
        items = []
        (state.alpha, state.blend, state.shadow, state.clips) = (1, .normal, nil, [])
    }
    public func beginTransparencyLayer(in rect: CGRect, auxiliaryInfo: [String: Any]?) {
        beginTransparencyLayer(auxiliaryInfo: auxiliaryInfo)
        clip(to: rect)
    }
    public func endTransparencyLayer() {
        guard let layer = layers.popLast() else { return }
        let inside = items.joined()
        (items, state) = (layer.items, layer.state)
        add(nil) { _ in "<g>\(inside)</g>" }
        restoreGState()
    }

    // MARK: Writing

    /// Adds one drawing to what is there, as the blend mode says. `shape` gives the drawing in a color, if it has one.
    private func add(_ color: CGColor?, _ shape: (CGColor) -> String) {
        func dressed(_ item: String, blend: String? = nil, isPlain: Bool = false) -> String {
            var look = ""
            if state.alpha < 1 { look += " opacity=\"\(Self.text(max(0, state.alpha)))\"" }
            if let shadow = state.shadow, !isPlain { look += " filter=\"url(#\(shadow))\"" }
            var item = look.isEmpty ? item : "<g\(look)>\(item)</g>"
            for clip in state.clips.reversed() { item = "<g \(clip)>\(item)</g>" }
            return blend.map { "<g style=\"mix-blend-mode:\($0)\">\(item)</g>" } ?? item
        }
        func masked(_ item: String, by mask: String, isAlpha: Bool = true) -> String {
            let name = define { "<mask id=\"\($0)\"\(self.whole)\(isAlpha ? " style=\"mask-type:alpha\"" : "")>\(mask)</mask>" }
            return "<g mask=\"url(#\(name))\">\(item)</g>"
        }
        /// Takes away what is there under the drawing. White stays and black goes.
        func erase(_ alpha: CGFloat) {
            let rest = "<rect width=\"\(width)\" height=\"\(height)\" fill=\"#fff\"/>" + dressed(shape(CGColor(gray: 0, alpha: alpha)), isPlain: true)
            if !items.isEmpty { items = [masked(items.joined(), by: rest, isAlpha: false)] }
        }
        let color = color ?? .black, there = items.joined()
        switch state.blend {
        case .normal: items.append(dressed(shape(color)))
        case .clear: erase(1)
        case .destinationOut: erase(color.alpha)
        case .copy:
            erase(1)
            items.append(dressed(shape(color)))
        case .sourceIn: items = [masked(dressed(shape(color)), by: there)]
        case .sourceAtop: items.append(masked(dressed(shape(color)), by: there))
        case .destinationIn: items = [masked(there, by: dressed(shape(color)))]
        case .destinationOver: items.insert(dressed(shape(color)), at: 0)
        case .sourceOut, .destinationAtop, .xor, .plusDarker:
            Self.reached("CGBlendMode.\(state.blend)", "it is drawn as normal")
            items.append(dressed(shape(color)))
        default:
            let name = "\(state.blend)".reduce(into: "") { $0 += $1.isUppercase ? "-" + $1.lowercased() : String($1) }
            items.append(dressed(shape(color), blend: name))
        }
    }

    private func define(_ element: (String) -> String) -> String {
        count += 1
        let name = "d\(count)"
        definitions += element(name)
        return name
    }
    private var whole: String { " maskUnits=\"userSpaceOnUse\" x=\"0\" y=\"0\" width=\"\(width)\" height=\"\(height)\"" }

    /// Core Graphics counts pixels from the bottom, and SVG from the top.
    private func placing(_ matrix: CGAffineTransform, as name: String = "transform") -> String {
        let m = matrix.concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(height)))
        return m == .identity ? "" : " \(name)=\"matrix(\([m.a, m.b, m.c, m.d, m.tx, m.ty].map(Self.text).joined(separator: " ")))\""
    }
    private static func text(_ value: CGFloat) -> String { text(Double(value)) }
    private static func text(_ value: Double) -> String {
        guard value.isFinite else { return "0" }
        let short = (value * 100_000).rounded() / 100_000
        return short == short.rounded() && abs(short) < 1e15 ? "\(Int(short))" : "\(short)"
    }
    private static func paint(_ name: String, _ opacity: String, _ color: CGColor) -> String {
        let parts = (color.components ?? [0, 1]).map { min(max(Double($0), 0), 1) }
        let channels = parts.count == 2 ? [parts[0], parts[0], parts[0]] : Array(parts.prefix(3))
        let hex = channels.map { channel in
            let digits = String(Int((channel * 255).rounded()), radix: 16)
            return digits.count == 1 ? "0" + digits : digits
        }.joined()
        return "\(name)=\"#\(hex)\"" + (parts.last! < 1 ? " \(opacity)=\"\(text(parts.last!))\"" : "")
    }
    private static func data(_ path: CGPath) -> String {
        func points(_ all: CGPoint...) -> String { all.map { "\(text($0.x)) \(text($0.y))" }.joined(separator: " ") }
        var result = ""
        Path(path).forEach { element in
            switch element {
            case .move(let to): result += "M" + points(to)
            case .line(let to): result += "L" + points(to)
            case .quadCurve(let to, let control): result += "Q" + points(control, to)
            case .curve(let to, let one, let two): result += "C" + points(one, two, to)
            case .closeSubpath: result += "Z"
            }
        }
        return result
    }
}

extension CGImage {
    /// The part of the picture inside the rectangle, in pixels, or nil if they don't meet.
    public func cropping(to rect: CGRect) -> CGImage? {
        let part = rect.integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !part.isEmpty, let context = CGContext(bounds: part, scale: 1, isOpaque: false) else { return nil }
        context.drawUpright(self, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
