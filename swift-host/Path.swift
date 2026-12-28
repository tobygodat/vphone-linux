import FoundationEssentials
import struct Foundation.CGPoint
import struct Foundation.CGRect
import struct Foundation.CGSize

extension Path: Equatable, LosslessStringConvertible {
    public enum Element: Equatable, Sendable {
        case move(to: CGPoint)
        case line(to: CGPoint)
        case quadCurve(to: CGPoint, control: CGPoint)
        case curve(to: CGPoint, control1: CGPoint, control2: CGPoint)
        case closeSubpath
    }

    private struct Content: Equatable {
        var elements: [Element] = []
        var start: CGPoint?
        /// Where a line went that had nothing to start from. It is not drawn, but the path is not empty.
        var stray: CGPoint?
        /// Set on the outline of a stroke. The path is the line in the middle of it.
        var stroke: StrokeStyle?
        var currentPoint: CGPoint?
    }
    private final class Kept: Lines {
        var content: Content
        init(_ content: Content) { self.content = content }
    }

    private var content: Content {
        get {
            if let later {
                var content = later.outline.path(in: CGRect(x: later.x, y: later.y, width: later.width, height: later.height)).content
                content.stroke = later.stroke ?? content.stroke
                return content
            }
            return (made as! Kept?)?.content ?? Content()
        }
        _modify {
            if later != nil || !isKnownUniquelyReferenced(&made) { (made, later) = (Kept(content), nil) }
            yield &(made as! Kept).content
        }
    }
    private(set) var elements: [Element] {
        get { content.elements }
        _modify { yield &content.elements }
    }
    private var start: CGPoint? { get { content.start } set { content.start = newValue } }
    private var stray: CGPoint? { get { content.stray } set { content.stray = newValue } }
    private(set) var stroke: StrokeStyle? { get { content.stroke } set { content.stroke = newValue } }
    public private(set) var currentPoint: CGPoint? {
        get { stroke == nil ? content.currentPoint : outlined.currentPoint }
        set { content.currentPoint = newValue }
    }

    public static func == (a: Path, b: Path) -> Bool { a.content == b.content }

    public init(_ build: (inout Path) -> Void) { build(&self) }
    public init(_ rect: CGRect) { addRect(rect) }
    public init(ellipseIn rect: CGRect) { addEllipse(in: rect) }
    public init(roundedRect rect: CGRect, cornerRadius: CGFloat, style: RoundedCornerStyle = .continuous) {
        addRoundedRect(in: rect, cornerSize: CGSize(width: cornerRadius, height: cornerRadius), style: style)
    }
    public init(roundedRect rect: CGRect, cornerSize: CGSize, style: RoundedCornerStyle = .continuous) {
        addRoundedRect(in: rect, cornerSize: cornerSize, style: style)
    }

    /// Reads what `description` writes.
    public init?(_ string: String) {
        var numbers: [CGFloat] = []
        func points() -> [CGPoint] { stride(from: 0, to: numbers.count, by: 2).map { CGPoint(x: numbers[$0], y: numbers[$0 + 1]) } }
        for word in string.split(whereSeparator: \.isWhitespace) {
            if let number = Double(word) { numbers.append(CGFloat(number)); continue }
            switch (word, numbers.count) {
            case ("m", 2): move(to: points()[0])
            case ("l", 2): addLine(to: points()[0])
            case ("q", 4): addQuadCurve(to: points()[1], control: points()[0])
            case ("c", 6): addCurve(to: points()[2], control1: points()[0], control2: points()[1])
            case ("h", 0): closeSubpath()
            default: return nil
            }
            numbers = []
        }
        if !numbers.isEmpty { return nil }
    }

    public var isEmpty: Bool { elements.isEmpty && stray == nil }

    public var description: String {
        if isEmpty { return "inf inf m inf inf l inf inf l inf inf l h" }
        func text(_ points: CGPoint...) -> String { points.map { "\(short($0.x)) \(short($0.y)) " }.joined() }
        func short(_ value: CGFloat) -> String { String(format: "%g", Double(value)) }
        return outlined.elements.map { element in
            switch element {
            case .move(let to): text(to) + "m"
            case .line(let to): text(to) + "l"
            case .quadCurve(let to, let control): text(control, to) + "q"
            case .curve(let to, let one, let two): text(one, two, to) + "c"
            case .closeSubpath: "h"
            }
        }.joined(separator: " ")
    }

    public func forEach(_ body: (Element) -> Void) { elements.forEach(body) }

    public mutating func move(to point: CGPoint) {
        if case .move = elements.last { elements.removeLast() }
        elements.append(.move(to: point))
        (start, currentPoint) = (point, point)
    }

    private mutating func add(_ element: Element, to end: CGPoint) {
        // As on Apple, a line right after a closed part is not drawn either.
        guard currentPoint != nil, elements.last != .closeSubpath else { stray = end; return }
        elements.append(element)
        currentPoint = end
    }
    public mutating func addLine(to point: CGPoint) { add(.line(to: point), to: point) }
    public mutating func addQuadCurve(to point: CGPoint, control: CGPoint) { add(.quadCurve(to: point, control: control), to: point) }
    public mutating func addCurve(to point: CGPoint, control1: CGPoint, control2: CGPoint) {
        add(.curve(to: point, control1: control1, control2: control2), to: point)
    }
    public mutating func closeSubpath() {
        guard let start, elements.last != .closeSubpath else { return }
        elements.append(.closeSubpath)
        currentPoint = start
    }

    public mutating func addLines(_ lines: [CGPoint]) {
        guard let first = lines.first else { return }
        move(to: first)
        for point in lines.dropFirst() { addLine(to: point) }
    }

    public mutating func addRect(_ rect: CGRect, transform: CGAffineTransform = .identity) {
        var path = Path()
        path.addLines([CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                       CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)])
        path.closeSubpath()
        addPath(path, transform: transform)
    }
    public mutating func addRects(_ rects: [CGRect], transform: CGAffineTransform = .identity) {
        for rect in rects { addRect(rect, transform: transform) }
    }

    public mutating func addEllipse(in rect: CGRect, transform: CGAffineTransform = .identity) {
        var path = Path()
        path.addArc(center: .zero, radius: 1, startAngle: .zero, endAngle: .radians(2 * .pi), clockwise: false)
        path.closeSubpath()
        addPath(path, transform: CGAffineTransform(a: rect.width / 2, b: 0, c: 0, d: rect.height / 2, tx: rect.midX, ty: rect.midY).concatenating(transform))
    }

    public mutating func addRoundedRect(
        in rect: CGRect, cornerSize: CGSize, style: RoundedCornerStyle = .continuous, transform: CGAffineTransform = .identity
    ) {
        let radii = Array(repeating: cornerSize, count: 4)
        addPath(Path(rect, corners: radii, style: style), transform: transform)
    }

    /// Corners from the top left, clockwise. Numbers of the continuous style are the ones that Apple's paths have.
    init(_ rect: CGRect, corners: [CGSize], style: RoundedCornerStyle) {
        let half = CGSize(width: rect.width / 2, height: rect.height / 2)
        let sizes = corners.map { CGSize(width: min(max($0.width, 0), half.width), height: min(max($0.height, 0), half.height)) }
        guard sizes.contains(where: { $0.width > 0 && $0.height > 0 }) else { addRect(rect); return }

        /// How far from the corner the points of the curve are, as shares of the radius.
        func far(_ radius: CGFloat, _ half: CGFloat) -> [CGFloat] {
            if style == .circular || radius <= 0 { return [1, 1 - arc] }
            let room = min(max((half / radius - 1) / 0.52866498, 0), 1)
            return [1 + 0.52866498 * room, 0.96 + 0.128493 * room, 0.82 + 0.048407 * room, 0.631494, 0.372824, 0.16906, 0.074911]
        }
        /// One corner, from the side it is reached by to the side it is left by.
        func corner(_ size: CGSize, x: CGFloat, y: CGFloat, right: CGFloat, down: CGFloat, fromSide: Bool) {
            let across = far(size.width, half.width), along = far(size.height, half.height)
            func at(_ w: CGFloat, _ h: CGFloat) -> CGPoint { CGPoint(x: x - right * w * size.width, y: y - down * h * size.height) }
            var points: [CGPoint]
            if style == .continuous, size.width <= 0 || size.height <= 0 {
                points = [at(0, 0)]
            } else if style == .circular {
                points = [at(0, along[0]), at(0, along[1]), at(across[1], 0), at(across[0], 0)]
            } else {
                points = [at(0, along[0]), at(0, along[1]), at(0, along[2]), at(across[6], along[3]), at(across[5], along[4]),
                          at(across[4], along[5]), at(across[3], along[6]), at(across[2], 0), at(across[1], 0), at(across[0], 0)]
            }
            if !fromSide { points.reverse() }
            if elements.isEmpty { move(to: CGPoint(x: rect.maxX, y: rect.midY)) }
            addLine(to: points[0])
            for index in stride(from: 1, to: points.count, by: 3) {
                addCurve(to: points[index + 2], control1: points[index], control2: points[index + 1])
            }
        }
        corner(sizes[2], x: rect.maxX, y: rect.maxY, right: 1, down: 1, fromSide: true)
        corner(sizes[3], x: rect.minX, y: rect.maxY, right: -1, down: 1, fromSide: false)
        corner(sizes[0], x: rect.minX, y: rect.minY, right: -1, down: -1, fromSide: true)
        corner(sizes[1], x: rect.maxX, y: rect.minY, right: 1, down: -1, fromSide: false)
        closeSubpath()
    }

    public mutating func addRelativeArc(
        center: CGPoint, radius: CGFloat, startAngle: Angle, delta: Angle, transform: CGAffineTransform = .identity
    ) {
        let first = startAngle.radians, turn = delta.radians
        func at(_ angle: Double, _ out: Double = 0) -> CGPoint {
            CGPoint(x: center.x + radius * CGFloat(cos(angle) - out * sin(angle)), y: center.y + radius * CGFloat(sin(angle) + out * cos(angle)))
                .applying(transform)
        }
        if currentPoint == nil || elements.last == .closeSubpath { move(to: at(first)) } else { addLine(to: at(first)) }
        var angle = first
        while abs(first + turn - angle) > 1e-9 {
            let step = min(max(first + turn - angle, -.pi / 2), .pi / 2)
            let out = 4 / 3 * tan(step / 4)
            addCurve(to: at(angle + step), control1: at(angle, out), control2: at(angle + step, -out))
            angle += step
        }
    }

    /// Angles grow clockwise on the screen, but `clockwise` is meant for axes that point up, as on Apple.
    public mutating func addArc(
        center: CGPoint, radius: CGFloat, startAngle: Angle, endAngle: Angle, clockwise: Bool, transform: CGAffineTransform = .identity
    ) {
        let full = 2 * Double.pi
        var turn = endAngle.radians - startAngle.radians
        if clockwise { turn = -turn }
        if turn < 0 { turn = turn.truncatingRemainder(dividingBy: full) + full } else if turn > full { turn = full + turn.truncatingRemainder(dividingBy: full) }
        addRelativeArc(center: center, radius: radius, startAngle: startAngle, delta: .radians(clockwise ? -turn : turn), transform: transform)
    }

    public mutating func addArc(tangent1End one: CGPoint, tangent2End two: CGPoint, radius: CGFloat, transform: CGAffineTransform = .identity) {
        guard let from = currentPoint?.applying(transform.inverted()) else { stray = one; return }
        let a = CGPoint(x: from.x - one.x, y: from.y - one.y), b = CGPoint(x: two.x - one.x, y: two.y - one.y)
        let lengths = (hypot(a.x, a.y), hypot(b.x, b.y)), cross = a.x * b.y - a.y * b.x
        guard lengths.0 > 0, lengths.1 > 0, radius > 0, abs(cross) > 1e-9 else { addLine(to: one.applying(transform)); return }
        let half = acos(min(max((a.x * b.x + a.y * b.y) / (lengths.0 * lengths.1), -1), 1)) / 2
        let away = radius / tan(half)
        let first = CGPoint(x: one.x + a.x / lengths.0 * away, y: one.y + a.y / lengths.0 * away)
        let side: CGFloat = cross > 0 ? 1 : -1
        let center = CGPoint(x: first.x - side * a.y / lengths.0 * radius, y: first.y + side * a.x / lengths.0 * radius)
        let start = atan2(first.y - center.y, first.x - center.x)
        addRelativeArc(center: center, radius: radius, startAngle: .radians(Double(start)),
                       delta: .radians(Double(-side * (.pi - 2 * half))), transform: transform)
    }

    public mutating func addPath(_ path: Path, transform: CGAffineTransform = .identity) {
        let path = path.applying(transform)
        if isEmpty { self = path; return }
        if path.stroke != nil || stroke != nil {
            self = outlined
            return addPath(path.outlined)
        }
        elements += path.elements
        if let point = path.currentPoint { (start, currentPoint) = (path.start, point) }
    }

    public func applying(_ transform: CGAffineTransform) -> Path {
        if transform == .identity { return self }
        var path = self
        if let stroke {
            let isEven = (transform.a, transform.b) == (transform.d, -transform.c) || (transform.a, transform.b) == (-transform.d, transform.c)
            guard isEven else { return outlined.applying(transform) }
            path.stroke = stroke.scaled(by: Double(hypot(transform.a, transform.b)))
        }
        path.elements = elements.map { element in
            switch element {
            case .move(let to): .move(to: to.applying(transform))
            case .line(let to): .line(to: to.applying(transform))
            case .quadCurve(let to, let control): .quadCurve(to: to.applying(transform), control: control.applying(transform))
            case .curve(let to, let one, let two):
                .curve(to: to.applying(transform), control1: one.applying(transform), control2: two.applying(transform))
            case .closeSubpath: .closeSubpath
            }
        }
        path.start = start?.applying(transform)
        path.stray = stray?.applying(transform)
        path.currentPoint = content.currentPoint?.applying(transform)
        return path
    }
    public func offsetBy(dx: CGFloat, dy: CGFloat) -> Path { applying(CGAffineTransform(translationX: dx, y: dy)) }

    /// Keeps the line in the middle and its style until something needs the area that the stroke covers.
    public func strokedPath(_ style: StrokeStyle) -> Path {
        var path = outlined
        path.stroke = style
        return path
    }
}

private let arc: CGFloat = 0.5522847498

/// A line or a curve with three handles, for measuring.
struct Piece {
    var points: [CGPoint]
    var startsPart = false

    func at(_ t: CGFloat) -> CGPoint {
        var points = points
        while points.count > 1 { points = zip(points, points.dropFirst()).map { mix($0, $1, t) } }
        return points[0]
    }

    /// The part between two positions along it.
    func cut(_ first: CGFloat, _ last: CGFloat) -> Piece {
        let count = points.count
        return Piece(points: (0..<count).map { index in
            var points = points
            for step in 0..<(count - 1) {
                let t = step < count - 1 - index ? first : last
                points = zip(points, points.dropFirst()).map { mix($0, $1, t) }
            }
            return points[0]
        })
    }

    var spots: [CGPoint] { points.count == 2 ? points : (0...64).map { at(CGFloat($0) / 64) } }
}

private func mix(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint { CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t) }

extension Path {
    var pieces: [Piece] {
        var result: [Piece] = []
        var start = CGPoint.zero, at = CGPoint.zero, isNew = true
        func add(_ points: CGPoint...) {
            result.append(Piece(points: [at] + points, startsPart: isNew))
            (at, isNew) = (points.last!, false)
        }
        for element in elements {
            switch element {
            case .move(let to): (start, at, isNew) = (to, to, true)
            case .line(let to): add(to)
            case .quadCurve(let to, let control): add(control, to)
            case .curve(let to, let one, let two): add(one, two, to)
            case .closeSubpath: if at != start { add(start) }
            }
        }
        return result
    }

    /// The smallest box around the lines and curves, without the handles of the curves.
    public var boundingRect: CGRect {
        var points: [CGPoint] = stray.map { [$0] } ?? []
        for case .move(let to) in elements { points.append(to) }
        for piece in pieces {
            let p = piece.points
            points.append(p.last!)
            for axis in [\CGPoint.x, \CGPoint.y] where p.count > 2 {
                let v = p.map { $0[keyPath: axis] }
                var turns: [CGFloat] = []
                if v.count == 3 {
                    turns = [(v[0] - v[1]) / (v[0] - 2 * v[1] + v[2])]
                } else {
                    let a = 3 * (v[1] - v[2]) + v[3] - v[0], b = 2 * (v[0] - 2 * v[1] + v[2]), c = v[1] - v[0]
                    if abs(a) < 1e-9 { turns = [-c / b] } else {
                        let root = (b * b - 4 * a * c).squareRoot()
                        turns = [(-b + root) / (2 * a), (-b - root) / (2 * a)]
                    }
                }
                points += turns.filter { $0 > 0 && $0 < 1 }.map(piece.at)
            }
        }
        guard let first = points.first else { return .null }
        var (low, high) = (first, first)
        for point in points {
            low = CGPoint(x: min(low.x, point.x), y: min(low.y, point.y))
            high = CGPoint(x: max(high.x, point.x), y: max(high.y, point.y))
        }
        let out = CGFloat(stroke?.lineWidth ?? 0) / 2
        return CGRect(x: low.x - out, y: low.y - out, width: high.x - low.x + 2 * out, height: high.y - low.y + 2 * out)
    }

    public func contains(_ point: CGPoint, eoFill: Bool = false) -> Bool {
        if let stroke {
            // Without its dashes and the points of its corners.
            return pieces.contains { piece in
                zip(piece.spots, piece.spots.dropFirst()).contains { a, b in
                    let (x, y) = (b.x - a.x, b.y - a.y), length = x * x + y * y
                    let t = length > 0 ? min(max(((point.x - a.x) * x + (point.y - a.y) * y) / length, 0), 1) : 0
                    return hypot(point.x - a.x - t * x, point.y - a.y - t * y) <= CGFloat(stroke.lineWidth) / 2
                }
            }
        }
        var turns = 0, start = CGPoint.zero, at = CGPoint.zero
        func cross(_ a: CGPoint, _ b: CGPoint) {
            guard (a.y <= point.y) != (b.y <= point.y) else { return }
            if a.x + (point.y - a.y) / (b.y - a.y) * (b.x - a.x) > point.x { turns += b.y > a.y ? 1 : -1 }
        }
        for piece in pieces {
            if piece.startsPart { cross(at, start); start = piece.points[0] }
            for (a, b) in zip(piece.spots, piece.spots.dropFirst()) { cross(a, b) }
            at = piece.points.last!
        }
        cross(at, start)
        return eoFill ? turns % 2 != 0 : turns != 0
    }

    /// The share of the path from start to end, by length.
    public func trimmedPath(from: CGFloat, to: CGFloat) -> Path {
        let (from, to) = (min(max(from, 0), 1), min(max(to, 0), 1))
        if from == 0, to == 1 { return self }
        if stroke != nil { return outlined.trimmedPath(from: from, to: to) }
        let pieces = pieces
        let lengths = pieces.map { piece in
            zip(piece.spots, piece.spots.dropFirst()).reduce(into: [CGFloat(0)]) { $0.append($0.last! + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y)) }
        }
        let total = lengths.reduce(0) { $0 + $1.last! }
        var path = Path(), done: CGFloat = 0
        for (piece, table) in zip(pieces, lengths) {
            let low = max(0, from * total - done), high = min(table.last!, to * total - done)
            done += table.last!
            guard high > low else { continue }
            func position(_ length: CGFloat) -> CGFloat {
                guard let next = table.firstIndex(where: { $0 >= length }) else { return 1 }
                if next == 0 { return 0 }
                return (CGFloat(next - 1) + (length - table[next - 1]) / (table[next] - table[next - 1])) / CGFloat(table.count - 1)
            }
            let points = piece.cut(position(low), position(high)).points
            if path.currentPoint == nil || piece.startsPart { path.move(to: points[0]) }
            switch points.count {
            case 2: path.addLine(to: points[1])
            case 3: path.addQuadCurve(to: points[2], control: points[1])
            default: path.addCurve(to: points[3], control1: points[1], control2: points[2])
            }
        }
        return path
    }
}

extension Path: Shape, Primitive {
    public func path(in rect: CGRect) -> Path { self }

    nonisolated public var _look: _Look { _Look(outline) }
    nonisolated var outline: Outline {
        var text = "", isFirst = true
        func add(_ name: String, _ points: CGPoint...) {
            text += (isFirst ? "[\"" : ",[\"") + name + "\""
            for point in points { text += ",\(finite(point.x)),\(finite(point.y))" }
            text += "]"
            isFirst = false
        }
        func finite(_ value: CGFloat) -> Double { value.isFinite ? min(max(Double(value), -1e6), 1e6) : 0 }
        for element in elements {
            switch element {
            case .move(let to): add("M", to)
            case .line(let to): add("L", to)
            case .quadCurve(let to, let control): add("Q", control, to)
            case .curve(let to, let one, let two): add("C", one, two, to)
            case .closeSubpath: add("Z")
            }
        }
        var detail = ",\"path\":[\(text)]"
        if let stroke { detail += ",\"outer\":[\(max(0, stroke.lineWidth))\(stroke.pen.map { ",\($0)" } ?? "")]" }
        return Outline(kind: .path, detail: detail)
    }
}

extension Outline {
    func path(in rect: CGRect) -> Path {
        var box = rect
        func number(_ name: String) -> [Double] {
            guard let start = detail.range(of: "\"\(name)\":") else { return [] }
            return detail[start.upperBound...].prefix { $0 != "\"" }.split { !"0123456789.-e".contains($0) }.compactMap { Double($0) }
        }
        if kind == .circle {
            let side = min(box.width, box.height)
            box = CGRect(x: box.midX - side / 2, y: box.midY - side / 2, width: side, height: side)
        }
        let inset = CGFloat(number("inset").last ?? 0)
        if inset != 0 { box = box.insetBy(dx: inset, dy: inset) }
        var path: Path
        switch kind {
        case .rectangle, .container: path = Path(box)
        case .circle, .ellipse: path = Path(ellipseIn: box)
        case .capsule: path = Path(roundedRect: box, cornerRadius: min(box.width, box.height) / 2)
        case .rounded:
            let size = number("cornerSize")
            path = Path(roundedRect: box, cornerSize: size.count == 2 ? CGSize(width: size[0], height: size[1])
                : CGSize(width: max(0, CGFloat(radius) - inset), height: max(0, CGFloat(radius) - inset)))
        case .uneven: path = Path(box, corners: number("corners").map { CGSize(width: $0, height: $0) }, style: .continuous)
        case .path: path = Path()
        }
        let trim = number("trim")
        if trim.count == 2 { path = path.trimmedPath(from: CGFloat(trim[0]), to: CGFloat(trim[1])) }
        return path
    }
}
