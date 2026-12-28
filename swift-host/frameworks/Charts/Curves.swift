import Foundation
@_spi(Resources) import SwiftUI

/// Draws through points the way d3's curves of the same names do.
struct Curve {
    let method: InterpolationMethod.Kind

    /// Adds the curve to a path that has already reached the first point.
    func add(_ p: [CGPoint], to path: inout Path) {
        guard p.count > 1 else { return }
        func far(_ a: CGPoint, _ b: CGPoint) -> Double { hypot(b.x - a.x, b.y - a.y) }
        if p.count == 2, case .step = method {} else if p.count == 2 { return path.addLine(to: p[1]) }
        switch method {
        case .linear: for point in p.dropFirst() { path.addLine(to: point) }
        case .step(let part):
            for (a, b) in zip(p, p.dropFirst()) {
                let x = a.x + (b.x - a.x) * part
                path.addLine(to: CGPoint(x: x, y: a.y))
                path.addLine(to: CGPoint(x: x, y: b.y))
                path.addLine(to: b)
            }
        case .cardinal(let tension):
            let k = (1 - tension) / 6
            for i in 0..<p.count - 1 {
                let before = p[max(i - 1, 0)], a = p[i], b = p[i + 1], after = p[min(i + 2, p.count - 1)]
                path.addCurve(to: b, control1: CGPoint(x: a.x + (b.x - before.x) * k, y: a.y + (b.y - before.y) * k),
                              control2: CGPoint(x: b.x - (after.x - a.x) * k, y: b.y - (after.y - a.y) * k))
            }
        case .catmullRom(let alpha):
            for i in 0..<p.count - 1 {
                let before = p[max(i - 1, 0)], a = p[i], b = p[i + 1], after = p[min(i + 2, p.count - 1)]
                let (d1, d2, d3) = (pow(far(before, a), alpha), pow(far(a, b), alpha), pow(far(b, after), alpha))
                var (one, two) = (a, b)
                if d1 > 1e-6 {
                    let (k, n) = (2 * d1 * d1 + 3 * d1 * d2 + d2 * d2, 3 * d1 * (d1 + d2))
                    one = CGPoint(x: (a.x * k - before.x * d2 * d2 + b.x * d1 * d1) / n, y: (a.y * k - before.y * d2 * d2 + b.y * d1 * d1) / n)
                }
                if d3 > 1e-6 {
                    let (k, n) = (2 * d3 * d3 + 3 * d3 * d2 + d2 * d2, 3 * d3 * (d3 + d2))
                    two = CGPoint(x: (b.x * k + a.x * d3 * d3 - after.x * d2 * d2) / n, y: (b.y * k + a.y * d3 * d3 - after.y * d2 * d2) / n)
                }
                path.addCurve(to: b, control1: one, control2: two)
            }
        case .monotone:
            let steps = zip(p, p.dropFirst()).map { (width: Double($1.x - $0.x), slope: $1.x == $0.x ? 0 : Double(($1.y - $0.y) / ($1.x - $0.x))) }
            var slopes = [Double](repeating: 0, count: p.count)
            for i in 1..<p.count - 1 {
                let (a, b) = (steps[i - 1], steps[i])
                guard a.slope * b.slope > 0, a.width + b.width != 0 else { continue }
                let middle = (a.slope * b.width + b.slope * a.width) / (a.width + b.width)
                slopes[i] = (a.slope < 0 ? -2 : 2) * min(abs(a.slope), abs(b.slope), abs(middle) / 2)
            }
            slopes[0] = (3 * steps[0].slope - slopes[1]) / 2
            slopes[p.count - 1] = (3 * steps.last!.slope - slopes[p.count - 2]) / 2
            for i in 0..<p.count - 1 {
                let third = (p[i + 1].x - p[i].x) / 3
                path.addCurve(to: p[i + 1], control1: CGPoint(x: p[i].x + third, y: p[i].y + third * slopes[i]),
                              control2: CGPoint(x: p[i + 1].x - third, y: p[i + 1].y - third * slopes[i + 1]))
            }
        }
    }

    func line(_ points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        add(points, to: &path)
        return path
    }
    func area(_ top: [CGPoint], _ bottom: [CGPoint]) -> Path {
        var path = line(top)
        guard let last = bottom.last else { return path }
        path.addLine(to: last)
        add(bottom.reversed(), to: &path)
        path.closeSubpath()
        return path
    }
}

/// A part of a ring between two angles, clockwise from the right. The inset moves both straight edges inwards.
func sectorPath(_ center: CGPoint, inner: Double, outer: Double, from start: Double, to end: Double, inset: Double, corner: Double) -> Path {
    var path = Path()
    guard outer > 0, end > start else { return path }
    func at(_ radius: Double, _ angle: Double) -> CGPoint { CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle)) }
    func arc(_ middle: CGPoint, _ radius: Double, _ from: Double, _ to: Double) {
        path.addRelativeArc(center: middle, radius: radius, startAngle: .radians(from), delta: .radians(to - from))
    }
    if end - start >= 2 * .pi - 1e-9 {
        path.addEllipse(in: CGRect(x: center.x - outer, y: center.y - outer, width: 2 * outer, height: 2 * outer))
        if inner > 0 {
            path.move(to: at(inner, 0))
            arc(center, inner, 0, -2 * .pi)
            path.closeSubpath()
        }
        return path
    }
    let half = (end - start) / 2
    func turn(_ across: Double, _ radius: Double) -> Double { asin(min(across / max(radius, 1e-9), 1)) }
    var corner = max(0, min(corner, (outer - inner) / 2))
    while corner > 0.1, turn(inset + corner, outer - corner) > half { corner *= 0.9 }
    if corner <= 0.1 { corner = 0 }
    let far = min(turn(inset + corner, outer - corner), half)
    arc(at(outer - corner, start + far), corner, start - .pi / 2, start + far)
    arc(center, outer, start + far, end - far)
    arc(at(outer - corner, end - far), corner, end - far, end + .pi / 2)
    let near = turn(inset + corner, inner + corner)
    if inner > 0, near < half {
        arc(at(inner + corner, end - near), corner, end + .pi / 2, end - near + .pi)
        arc(center, inner, end - near, start + near)
        arc(at(inner + corner, start + near), corner, start + near + .pi, start + 1.5 * .pi)
    } else {
        path.addLine(to: at(half < .pi / 2 ? min(max(inset / sin(half), inner), outer) : max(inset, inner), start + half))
    }
    path.closeSubpath()
    return path
}
