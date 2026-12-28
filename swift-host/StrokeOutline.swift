import struct Foundation.CGPoint
import FoundationEssentials

/// One line or curve of a path, with the way it points at some places along it.
private struct Stretch {
    let spots: [(at: CGPoint, way: CGPoint)]

    init?(_ piece: Piece) {
        let count = piece.points.count == 2 ? 1 : 32
        spots = (0...count).compactMap { index in
            let t = CGFloat(index) / CGFloat(count)
            let a = piece.at(max(0, t - 0.001)), b = piece.at(min(1, t + 0.001)), length = hypot(b.x - a.x, b.y - a.y)
            return length > 0 ? (piece.at(t), CGPoint(x: (b.x - a.x) / length, y: (b.y - a.y) / length)) : nil
        }
        if spots.isEmpty { return nil }
    }
    private init(_ spots: [(at: CGPoint, way: CGPoint)]) { self.spots = spots }
    var reversed: Stretch { Stretch(spots.reversed().map { ($0.at, CGPoint(x: -$0.way.x, y: -$0.way.y)) }) }
}

extension Path {
    /// The area that a stroke covers, in the order of Apple's StrokePixels recording: first the side to the right of the way the path
    /// goes, then the other one back. A closed part gives two rings, and an inner corner is left as the two lines that cross there.
    var outlined: Path {
        guard let stroke else { return self }
        var result = Path()
        let half = CGFloat(stroke.lineWidth) / 2
        guard half > 0, half.isFinite else { return result }

        func arc(_ center: CGPoint, from: CGPoint, by angle: CGFloat) -> [CGPoint] {
            let steps = max(2, Int(abs(angle) / .pi * 32))
            return (1..<steps).map { step in
                let turn = angle * CGFloat(step) / CGFloat(steps), (x, y) = (from.x * cos(turn) - from.y * sin(turn), from.x * sin(turn) + from.y * cos(turn))
                return CGPoint(x: center.x + x * half, y: center.y + y * half)
            }
        }
        func aside(_ way: CGPoint) -> CGPoint { CGPoint(x: -way.y, y: way.x) }
        func join(_ at: CGPoint, _ a: CGPoint, _ b: CGPoint) -> [CGPoint] {
            let cross = a.x * b.y - a.y * b.x, along = a.x * b.x + a.y * b.y
            guard cross < -1e-3 || along < -0.999 else { return [] }
            switch stroke.lineJoin {
            case .bevel: return []
            case .round: return arc(at, from: aside(a), by: atan2(cross, along) - (cross > 0 ? 2 * .pi : 0))
            case .miter:
                // How far the corner is, in halves of the width.
                let reach = (2 / (1 + along)).squareRoot()
                guard along > -0.999, Double(reach) <= stroke.miterLimit else { return [] }
                let (n, m) = (aside(a), aside(b))
                return [CGPoint(x: at.x + (n.x + m.x) / (1 + along) * half, y: at.y + (n.y + m.y) / (1 + along) * half)]
            }
        }
        func side(_ edges: [Stretch], isClosed: Bool) -> [CGPoint] {
            var points: [CGPoint] = []
            for (index, edge) in edges.enumerated() {
                points += edge.spots.map { CGPoint(x: $0.at.x + aside($0.way).x * half, y: $0.at.y + aside($0.way).y * half) }
                guard index + 1 < edges.count || isClosed else { continue }
                points += join(edge.spots.last!.at, edge.spots.last!.way, edges[(index + 1) % edges.count].spots[0].way)
            }
            return points
        }
        func cap(_ at: CGPoint, _ way: CGPoint) -> [CGPoint] {
            switch stroke.lineCap {
            case .butt: return []
            case .round: return arc(at, from: aside(way), by: -.pi)
            case .square:
                return [CGFloat(1), -1].map { CGPoint(x: at.x + (way.x + aside(way).x * $0) * half, y: at.y + (way.y + aside(way).y * $0) * half) }
            }
        }
        func add(_ points: [CGPoint]) {
            guard let first = points.first else { return }
            result.move(to: first)
            for point in points.dropFirst() { result.addLine(to: point) }
            result.closeSubpath()
        }
        func draw(_ part: Path, isClosed: Bool) {
            let edges = part.pieces.compactMap(Stretch.init)
            guard let first = edges.first?.spots.first, let last = edges.last?.spots.last else {
                if stroke.lineCap != .butt, part.elements.count > 1, let at = part.currentPoint {
                    let way = CGPoint(x: 1, y: 0)
                    add(cap(at, way) + cap(at, CGPoint(x: -1, y: 0)))
                }
                return
            }
            let back = edges.reversed().map(\.reversed)
            if isClosed {
                let near = side(edges, isClosed: true)
                add(near + near.prefix(1))
                // The way back starts where the path does, before the corner there.
                let ring = side(back, isClosed: true), corner = 1 + join(first.at, back.last!.spots.last!.way, back[0].spots[0].way).count
                add(ring.suffix(corner) + ring.dropLast(corner) + ring.suffix(corner).prefix(1))
            } else {
                add(side(edges, isClosed: false) + cap(last.at, last.way) + side(back, isClosed: false) + cap(first.at, CGPoint(x: -first.way.x, y: -first.way.y)))
            }
        }
        for (part, isClosed) in parts {
            let dash = stroke.dash.map { max(0, CGFloat($0)) }, period = dash.reduce(0, +) * (dash.count % 2 == 0 ? 1 : 2)
            let total = part.length
            guard period > 0, total > 0, total / period < 5000 else {
                draw(part, isClosed: isClosed)
                continue
            }
            let phase = CGFloat(stroke.dashPhase).truncatingRemainder(dividingBy: period)
            var (at, index) = (phase > 0 ? -phase : -phase - (phase < 0 ? period : 0), 0)
            while at < total {
                let end = at + dash[index % dash.count]
                if index % 2 == 0, end > 0, end > at { draw(part.trimmedPath(from: max(0, at) / total, to: min(end, total) / total), isClosed: false) }
                (at, index) = (end, index + 1)
            }
        }
        return result
    }

    private var length: CGFloat {
        pieces.reduce(0) { sum, piece in sum + zip(piece.spots, piece.spots.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) } }
    }

    /// Each part from one move to the next, without a stroke.
    private var parts: [(path: Path, isClosed: Bool)] {
        var result: [(path: Path, isClosed: Bool)] = []
        var part = Path(), start = CGPoint.zero
        func finish(_ isClosed: Bool) { if part.elements.count > 1 { result.append((part, isClosed)) } }
        for element in elements {
            switch element {
            case .move(let to):
                finish(false)
                (part, start) = (Path(), to)
                part.move(to: to)
            case .closeSubpath:
                part.closeSubpath()
                finish(true)
                part = Path()
                part.move(to: start)
            case .line(let to): part.addLine(to: to)
            case .quadCurve(let to, let control): part.addQuadCurve(to: to, control: control)
            case .curve(let to, let one, let two): part.addCurve(to: to, control1: one, control2: two)
            }
        }
        finish(false)
        return result
    }
}

extension StrokeStyle {
    /// This style on a path that is `growth` times as large.
    func scaled(by growth: Double) -> StrokeStyle {
        var style = self
        (style.lineWidth, style.dash, style.dashPhase) = (lineWidth * growth, dash.map { $0 * growth }, dashPhase * growth)
        return style
    }
}

/// The line along a shape. Apps that only draw it don't link what changes it.
extension StrokedShape {
    private var line: EditedShape {
        let look = _look, style = look.stroke!
        var inside = look
        inside.stroke = nil
        return EditedShape(_look: _Look((look.own as? PathLook ?? PathLook(EditedShape(_look: inside))).then { path, _ in path.strokedPath(style) }))
    }
    nonisolated public func trim(from start: Double = 0, to end: Double = 1) -> some Shape { line.trim(from: start, to: end) }
    public func stroke(_ content: some ShapeStyle, lineWidth: Double = 1) -> some View { line.stroke(content, lineWidth: lineWidth) }
    public func stroke(_ content: some ShapeStyle, style: StrokeStyle) -> some View { line.stroke(content, style: style) }
    public func stroke(lineWidth: Double = 1) -> StrokedShape { line.stroke(lineWidth: lineWidth) }
    public func stroke(style: StrokeStyle) -> StrokedShape { line.stroke(style: style) }
}

extension Path {
    @MainActor public func stroke(_ content: some ShapeStyle, lineWidth: Double = 1) -> some View { stroke(content, style: StrokeStyle(lineWidth: lineWidth)) }
    @MainActor public func stroke(_ content: some ShapeStyle, style: StrokeStyle) -> some View { EditedShape(_look: outlined._look).stroke(content, style: style) }
}
