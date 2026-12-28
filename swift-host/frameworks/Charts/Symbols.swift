import Foundation
@_spi(Resources) import SwiftUI

public protocol ChartSymbolShape: Shape {
    /// The part of the unit square that looks as large as the symbols of the same size.
    nonisolated var perceptualUnitRect: CGRect { get }
}
extension ChartSymbolShape { public nonisolated var perceptualUnitRect: CGRect { CGRect(x: 0, y: 0, width: 1, height: 1) } }

public struct AnyChartSymbolShape: ChartSymbolShape {
    private let outline: @Sendable (CGRect) -> Path
    public let perceptualUnitRect: CGRect
    public nonisolated init(_ shape: some ChartSymbolShape) {
        outline = { shape.path(in: $0) }
        perceptualUnitRect = shape.perceptualUnitRect
    }
    public nonisolated func path(in rect: CGRect) -> Path { outline(rect) }
}
extension AnyChartSymbolShape {
    func filled(_ style: AnyShapeStyle, _ size: CGSize) -> Group {
        Group(any: path(in: CGRect(origin: .zero, size: size)).fill(style).frame(width: Double(size.width), height: Double(size.height)))
    }
}
extension Circle: ChartSymbolShape {}

public struct BasicChartSymbolShape: ChartSymbolShape {
    enum Kind { case circle, square, triangle, diamond, pentagon, plus, cross, asterisk }
    let kind: Kind
    var line: Double?

    public func strokeBorder(lineWidth: CGFloat = 1) -> some ChartSymbolShape { Self(kind: kind, line: lineWidth) }

    /// The corners on a circle, the first one at the top.
    private nonisolated func corners(_ count: Int, _ rect: CGRect, radius: Double) -> [CGPoint] {
        (0..<count).map {
            let turn = Double($0) / Double(count) * 2 * .pi
            return CGPoint(x: rect.midX + radius * sin(turn), y: rect.midY - radius * cos(turn))
        }
    }

    public nonisolated func path(in whole: CGRect) -> Path {
        let rect = whole.insetBy(dx: (line ?? 0) / 2, dy: (line ?? 0) / 2), half = min(rect.width, rect.height) / 2
        var path = Path()
        func close(_ points: [CGPoint]) {
            path.addLines(points)
            path.closeSubpath()
        }
        /// Bars through the middle, as one outline.
        func bars(_ count: Int, turned: Double) {
            let thick = half * 0.3
            for index in 0..<count {
                let turn = turned + Double(index) * .pi / Double(count), (x, y) = (cos(turn), sin(turn))
                close([(-half, -thick), (half, -thick), (half, thick), (-half, thick)].map {
                    CGPoint(x: rect.midX + $0.0 * x - $0.1 * y, y: rect.midY + $0.0 * y + $0.1 * x)
                })
            }
        }
        switch kind {
        case .circle: path.addEllipse(in: rect)
        case .square: path.addRect(rect.insetBy(dx: rect.width * 0.057, dy: rect.height * 0.057))
        case .triangle: close(corners(3, rect, radius: half * 1.2))
        case .diamond: close(corners(4, rect, radius: half * 1.2))
        case .pentagon: close(corners(5, rect, radius: half * 1.08))
        case .plus: bars(2, turned: 0)
        case .cross: bars(2, turned: .pi / 4)
        case .asterisk: bars(3, turned: .pi / 2)
        }
        return line.map { path.strokedPath(StrokeStyle(lineWidth: $0)) } ?? path
    }

    /// The order in which `symbol(by:)` hands them out.
    static let all: [Kind] = [.circle, .square, .triangle, .diamond, .pentagon, .plus, .cross, .asterisk]
}

extension ChartSymbolShape where Self == BasicChartSymbolShape {
    public nonisolated static var circle: Self { Self(kind: .circle) }
    public nonisolated static var square: Self { Self(kind: .square) }
    public nonisolated static var triangle: Self { Self(kind: .triangle) }
    public nonisolated static var diamond: Self { Self(kind: .diamond) }
    public nonisolated static var pentagon: Self { Self(kind: .pentagon) }
    public nonisolated static var plus: Self { Self(kind: .plus) }
    public nonisolated static var cross: Self { Self(kind: .cross) }
    public nonisolated static var asterisk: Self { Self(kind: .asterisk) }
}
