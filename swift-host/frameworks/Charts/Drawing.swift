import Foundation
@_spi(Resources) import SwiftUI

extension View {
    /// Puts a view in a frame that counts from the corner of the room around it.
    func placed(_ frame: CGRect) -> Group {
        Group(any: self.frame(width: Double(frame.width), height: Double(frame.height)).position(x: Double(frame.midX), y: Double(frame.midY)))
    }
}

extension Sizes.Piece {
    /// Shows the view at its own size in the middle of the frame. The frame is an estimate that could cut a text short.
    func placed(_ frame: CGRect) -> Group { Group(any: view.fixedSize().position(x: Double(frame.midX), y: Double(frame.midY))) }
}

/// One mark with its place in the plot.
struct PlacedMark {
    var item: _ChartItem
    /// The bar, rule or symbol, or what surrounds a sector. A point has no size.
    var frame: CGRect
    /// The end of a bar where its value is.
    var tip: Edge?
    /// Where the other edge of an area is.
    var base: CGPoint?
    var sector: (start: Double, end: Double, inner: Double, outer: Double)?
}

/// Draws the marks in the plot, whose corner is at zero.
@MainActor struct MarkDrawing {
    let marks: [PlacedMark]
    let size: CGSize
    let looks: Looks

    var view: Group {
        // Lines and areas are drawn at the place of their first point.
        var runs: [(z: Double, marks: [PlacedMark])] = [], known: [[AnyHashable?]: Int] = [:]
        for mark in marks {
            guard mark.item.kind == .line || mark.item.kind == .area else {
                runs.append((mark.item.z, [mark]))
                continue
            }
            let key = [AnyHashable(mark.item.kind)] + mark.item.group.map { $0.map { AnyHashable($0) } }
            if let index = known[key] {
                runs[index].marks.append(mark)
            } else {
                known[key] = runs.count
                runs.append((mark.item.z, [mark]))
            }
        }
        let order = runs.indices.sorted { (runs[$0].z, $0) < (runs[$1].z, $1) }
        return Group(any: ZStack(alignment: .topLeading) { ForEach(order, id: \.self) { index in finished(runs[index].marks) } })
    }

    @ViewBuilder private func finished(_ run: [PlacedMark]) -> Group {
        let item = run[0].item
        let clipped = item.clip.map { $0(drawn(run)) } ?? drawn(run)
        let masked = item.mask == nil ? clipped : Group(any: clipped.mask { looks.masks(item.mask!) })
        let seen = item.opacity == 1 ? masked : Group(any: masked.opacity(item.opacity))
        let sharp = item.blur == 0 ? seen : Group(any: seen.blur(radius: item.blur))
        if let shadow = item.shadow { sharp.shadow(color: shadow.color, radius: shadow.radius, x: shadow.x, y: shadow.y) } else { sharp }
    }

    @ViewBuilder private func drawn(_ run: [PlacedMark]) -> Group {
        let item = run[0].item, style = looks.style(item)
        switch item.kind {
        case .bar, .rectangle:
            bar(run[0]).fill(style).placed(run[0].frame)
        case .rule:
            Path { path in
                path.move(to: CGPoint(x: run[0].frame.minX, y: run[0].frame.minY))
                path.addLine(to: CGPoint(x: run[0].frame.maxX, y: run[0].frame.maxY))
            }.stroke(style, style: item.line ?? looks.line(item) ?? StrokeStyle(lineWidth: 2, lineCap: .round))
        case .point: symbol(run[0], style)
        case .line:
            Curve(method: (item.curve ?? .linear).kind).line(run.map(\.frame.origin))
                .stroke(style, style: item.line ?? looks.line(item) ?? StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            if item.symbol != nil || item.symbolBy != nil || item.symbolView != nil {
                ForEach(run.indices, id: \.self) { index in symbol(run[index], looks.style(run[index].item)) }
            }
        case .area:
            let path = Curve(method: (item.curve ?? .linear).kind).area(run.map(\.frame.origin), run.map { $0.base ?? $0.frame.origin })
            // A gradient spans the area itself.
            let box = path.boundingRect
            path.offsetBy(dx: -box.minX, dy: -box.minY).fill(style).placed(box)
        case .sector:
            if let sector = run[0].sector {
                let whole = CGPoint(x: size.width / 2, y: size.height / 2)
                let path = sectorPath(whole, inner: sector.inner, outer: sector.outer, from: sector.start, to: sector.end,
                                      inset: item.inset ?? 0, corner: item.corner ?? 0)
                let box = path.boundingRect
                path.offsetBy(dx: -box.minX, dy: -box.minY).fill(style).placed(box)
            }
        }
    }

    /// Bars are round at the end of their value, and rectangles all around.
    private func bar(_ mark: PlacedMark) -> UnevenRoundedRectangle {
        let item = mark.item, most = min(mark.frame.width, mark.frame.height) / 2
        guard item.kind == .bar, let tip = mark.tip else {
            let corner = min(item.corner ?? 0, most)
            return UnevenRoundedRectangle(topLeadingRadius: corner, bottomLeadingRadius: corner, bottomTrailingRadius: corner, topTrailingRadius: corner)
        }
        let far = min(item.corner ?? (item.isTip ? Usual.barTip : 0), most), near = item.isFoot ? min(item.corner ?? Usual.barTip, most) : 0
        func corner(_ one: Edge, _ other: Edge) -> Double { tip == one || tip == other ? far : near }
        return UnevenRoundedRectangle(topLeadingRadius: corner(.top, .leading), bottomLeadingRadius: corner(.bottom, .leading),
                                      bottomTrailingRadius: corner(.bottom, .trailing), topTrailingRadius: corner(.top, .trailing))
    }

    @ViewBuilder private func symbol(_ mark: PlacedMark, _ style: AnyShapeStyle) -> Group {
        let item = mark.item, middle = CGPoint(x: mark.frame.midX, y: mark.frame.midY)
        if let view = item.symbolView {
            view.position(x: Double(middle.x), y: Double(middle.y))
        } else {
            let size = looks.size(item)
            if size.width > 0, size.height > 0 {
                looks.symbol(item).filled(style, size).placed(CGRect(x: middle.x - size.width / 2, y: middle.y - size.height / 2, width: size.width, height: size.height))
            }
        }
    }
}

/// Which color, symbol and line each value gets.
@MainActor struct Looks {
    var styles: LookScale<AnyShapeStyle>, symbols: LookScale<AnyChartSymbolShape>, lines: LookScale<StrokeStyle>, sizes: LookScale<CGFloat>
    let masks: ([_ChartItem]) -> Group

    static let colors: [Color] = [.blue, .green, .orange, .purple, .red, .cyan, .yellow, .pink, .brown, .indigo, .mint, .teal]

    init(_ items: [_ChartItem], _ options: ChartOptions, masks: @escaping ([_ChartItem]) -> Group) {
        self.masks = masks
        styles = LookScale(items.compactMap(\.styleBy), options.styles, usual: Self.colors.map { AnyShapeStyle($0) })
        symbols = LookScale(items.compactMap(\.symbolBy), options.symbols, usual: BasicChartSymbolShape.all.map { AnyChartSymbolShape(BasicChartSymbolShape(kind: $0)) })
        lines = LookScale(items.compactMap(\.lineBy), options.lines, usual: [[], [6, 4], [2, 3], [8, 3, 2, 3]].map {
            StrokeStyle(lineWidth: 2, lineCap: .butt, lineJoin: .round, dash: $0 as [Double])
        })
        sizes = LookScale(items.compactMap(\.sizeBy), options.sizes, usual: [])
    }

    func style(_ item: _ChartItem) -> AnyShapeStyle { item.style ?? item.styleBy.flatMap { styles[$0] } ?? AnyShapeStyle(Self.colors[0]) }
    func symbol(_ item: _ChartItem) -> AnyChartSymbolShape { item.symbol ?? item.symbolBy.flatMap { symbols[$0] } ?? AnyChartSymbolShape(BasicChartSymbolShape.circle) }
    func line(_ item: _ChartItem) -> StrokeStyle? { item.lineBy.flatMap { lines[$0] } }
    func size(_ item: _ChartItem) -> CGSize {
        if case .exact(let size) = item.size { return size }
        var area = 16 * Double.pi
        if case .area(let own) = item.size { area = own } else if let value = item.sizeBy { area = size(of: value) ?? area }
        let side = 2 * (max(area, 0) / .pi).squareRoot()
        return CGSize(width: side, height: side)
    }
    /// Numbers get a size between the smallest and the largest.
    private func size(of value: _Plotted) -> Double? {
        let ends = sizes.range.isEmpty ? [20, 400] : sizes.range.map { Double($0) }, all = sizes.domain.compactMap(\.amount)
        guard sizes.look == nil, let amount = value.amount, let low = all.min(), let high = all.max(), high > low else { return sizes[value].map { Double($0) } }
        return ends.first! + (ends.last! - ends.first!) * (amount - low) / (high - low)
    }
}

struct LookScale<Look> {
    var domain: [_Plotted] = []
    var range: [Look]
    let look: ((_Plotted) -> Look?)?

    init(_ values: [_Plotted], _ options: LookOptions<Look>, usual: [Look]) {
        var seen: Set<_Plotted> = []
        domain = options.domain ?? values.filter { seen.insert($0).inserted }
        range = options.range.isEmpty ? usual : options.range
        look = options.look
    }
    subscript(value: _Plotted) -> Look? {
        if let look { return look(value) }
        guard !range.isEmpty, let index = domain.firstIndex(of: value) else { return nil }
        return range[index % range.count]
    }
}
