import Foundation
@_spi(Resources) import SwiftUI

/// Marks in a plot with its axes and a legend.
public struct Chart: View {
    private let items: [_ChartItem]
    @Environment(\.chart) private var options
    @Environment(\.calendar) private var calendar
    @Environment(\.timeZone) private var timeZone
    @Environment(\.locale) private var locale

    public init(@ChartContentBuilder content: () -> _ChartItems) { items = content()._items }
    public init<Data: RandomAccessCollection>(_ data: Data, @ChartContentBuilder content: (Data.Element) -> _ChartItems) where Data.Element: Identifiable {
        items = data.flatMap { content($0)._items }
    }
    public init<Data: RandomAccessCollection, ID: Hashable>(
        _ data: Data, id: KeyPath<Data.Element, ID>, @ChartContentBuilder content: (Data.Element) -> _ChartItems
    ) {
        items = data.flatMap { content($0)._items }
    }

    public var body: some View {
        var calendar = calendar
        (calendar.timeZone, calendar.locale) = (timeZone, locale)
        // Weeks start on Sunday unless the locale names a country, as in the date picker.
        if [nil, "001"].contains(locale.region?.identifier) { calendar.firstWeekday = 1 }
        let words = Words(calendar: calendar, locale: locale)
        return GeometryReader { geometry in
            Measured { sizes in ChartBoard(items: items, options: options, words: words, geometry: geometry, sizes: sizes).view }
        }
    }
}

/// The plot, for `chartPlotStyle`.
public struct ChartPlotContent: View {
    let marks: Group
    public var body: some View { marks }
}

/// What the chart writes at its axes by itself.
struct Words {
    let calendar: Calendar, locale: Locale

    /// `step` is the time between two marks.
    func text(_ value: _Plotted, step: Double) -> String {
        switch value {
        case .name(let name): return name
        case .number(let number): return number.formatted(.number.locale(locale))
        case .date(let seconds):
            let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            let day = 86_400.0
            let date = Date(timeIntervalSince1970: seconds)
            return switch step {
            case ..<59: date.formatted(style.hour().minute().second())
            case ..<3599: date.formatted(style.hour().minute())
            case ..<(0.9 * day): date.formatted(style.hour())
            case ..<(27 * day): date.formatted(style.month(.abbreviated).day())
            case ..<(360 * day): date.formatted(style.month(.abbreviated))
            default: date.formatted(style.year())
            }
        }
    }
}

/// The numbers behind Apple's layout. Recordings in tobygodat/swiftui-reference show them.
enum Usual {
    static let labelFont = Font.caption2, labelGap = (x: 4.0, y: 4.0), legendFont = Font.caption2, legendGap = 4.0
    static let barPart = 0.7, barTip = 2.0, behind = 4.0, noteGap = 4.0, tick = 4.0
    static let titleGap = 7.67, besideGap = 8.0, numbers = 4
    static let gridColor = Color.primary.opacity(0.13)
}

@MainActor struct ChartBoard {
    let items: [_ChartItem]
    let options: ChartOptions
    let words: Words
    let geometry: GeometryProxy
    let sizes: Sizes

    /// An axis, what it marks, and the room it takes beside the plot.
    private struct Side {
        struct Row {
            let marks: AxisMarks, values: [_Plotted]
            var labels: [(value: _Plotted, part: _AxisPart, options: _AxisPart.LabelOptions, piece: Sizes.Piece, size: CGSize)] = []
            var lines: [(value: _Plotted, part: _AxisPart)] = []
            var isAfter: Bool
            var ticks = 0.0
        }
        var rows: [Row] = []
        /// Before the plot (leading or top) and after it.
        var before = 0.0, after = 0.0
    }

    var view: Group {
        let items = Stacks.resolved(items), all = geometry.size
        let looks = Looks(items, options) { _ in Group {} }
        var room = CGRect(origin: .zero, size: all)
        var extras: [Group] = []
        if let (view, frame) = legend(looks, items, &room) { extras.append(view.placed(frame)) }
        extras += titles(options.y.titles, isX: false, &room) + titles(options.x.titles, isX: true, &room)

        let isPie = items.contains { $0.kind == .sector }
        var x = scale(items, isX: true, length: room.width), height = room.height
        if !isPie, items.contains(where: { !$0.notes.isEmpty }) {
            let below = side(x, isX: true)
            height -= below.before + below.after
        }
        let y = scale(items, isX: false, length: height)
        let vertical = isPie ? Side() : side(y, isX: false)
        var plot = CGRect(x: room.minX + vertical.before, y: room.minY, width: max(1, room.width - vertical.before - vertical.after), height: room.height)
        x.scale = stretched(x.scale, isX: true, plot.width)
        let horizontal = isPie ? Side() : side(x, isX: true)
        plot = CGRect(x: plot.minX, y: room.minY + horizontal.before, width: plot.width, height: max(1, room.height - horizontal.before - horizontal.after))

        // A plot style may give the plot another size, before anything is drawn in it.
        if let style = options.plotStyle {
            let size = sizes.piece(style(ChartPlotContent(marks: Group(any: Color.clear)))).size(width: plot.width, height: plot.height)
            plot = CGRect(origin: plot.origin, size: size)
        }
        let frames = (x: stretched(x.scale, isX: true, plot.width), y: stretched(y.scale, isX: false, plot.height))
        return board(items, looks, plot, frames.x, frames.y, horizontal, vertical, extras)
    }

    private func board(
        _ items: [_ChartItem], _ looks: Looks, _ plot: CGRect, _ x: Scale, _ y: Scale, _ horizontal: Side, _ vertical: Side, _ extras: [Group]
    ) -> Group {
        let all = geometry.size
        let total = items.reduce(0) { $0 + ($1.kind == .sector ? max(0, $1.amount) : 0) }
        let proxy = ChartProxy(frame: ChartFrame(x: x, y: y, plot: plot, geometry: geometry, options: options, total: total))

        let placing = Placing(x: x, y: y, size: plot.size, total: total, looks: looks)
        let marks = placing.placed(items)
        let drawing = MarkDrawing(marks: marks, size: plot.size, looks: Looks(items, options) { masks in
            MarkDrawing(marks: placing.placed(Stacks.resolved(masks)), size: plot.size, looks: looks).view
        })
        let drawn = Group(any: drawing.view.frame(width: Double(plot.width), height: Double(plot.height)))
        let styled = options.plotStyle.map { $0(ChartPlotContent(marks: drawn)) } ?? drawn
        let axes = lines(horizontal, x, plot, isX: true) + lines(vertical, y, plot, isX: false)
        let labels = labels(horizontal, x, plot, all, isX: true) + labels(vertical, y, plot, all, isX: false)
        let front = labels + extras + elements(marks, plot) + notes(marks, plot, all)

        let board = Group(any: ZStack(alignment: .topLeading) {
            layers(options.below, proxy, all)
            ForEach(axes.indices, id: \.self) { index in axes[index] }
            styled.placed(plot)
            ForEach(front.indices, id: \.self) { index in front[index] }
            layers(options.above, proxy, all)
        }.frame(width: Double(all.width), height: Double(all.height)))
        return touched(board, proxy)
    }

    private func layers(_ layers: [ChartOptions.Layer], _ proxy: ChartProxy, _ all: CGSize) -> Group {
        Group(any: ForEach(layers.indices, id: \.self) { index in
            Group(any: layers[index].content(proxy)).frame(width: Double(all.width), height: Double(all.height), alignment: layers[index].alignment)
        })
    }

    private func touched(_ board: Group, _ proxy: ChartProxy) -> Group {
        if let gesture = options.gesture { return gesture(proxy, board) }
        let frame = proxy.frame.plot
        if options.x.select != nil || options.y.select != nil || options.selectAngle != nil {
            func choose(_ point: CGPoint?) {
                let inside = point.flatMap { frame.contains($0) ? $0 : nil }
                if let inside {
                    proxy.selectXValue(at: inside.x - frame.minX)
                    proxy.selectYValue(at: inside.y - frame.minY)
                    proxy.selectAngleValue(at: proxy.angle(at: inside))
                } else {
                    options.x.select?(nil)
                    options.y.select?(nil)
                    options.selectAngle?(nil)
                }
            }
            return Group(any: board.gesture(DragGesture(minimumDistance: 0).onChanged { choose($0.location) }.onEnded { _ in choose(nil) }))
        }
        guard options.x.selectsRange || options.y.selectsRange else { return board }
        return Group(any: board.gesture(DragGesture().onChanged {
            proxy.selectXRange(from: $0.startLocation.x - frame.minX, to: $0.location.x - frame.minX)
            proxy.selectYRange(from: $0.startLocation.y - frame.minY, to: $0.location.y - frame.minY)
        }.onEnded { _ in
            options.x.selectRange(nil)
            options.y.selectRange(nil)
        }))
    }

    // MARK: Scales

    /// The same scale in a plot of another size.
    private func stretched(_ scale: Scale, isX: Bool, _ length: Double) -> Scale {
        var scale = scale
        let own = isX ? options.x : options.y
        // Numbers grow upwards, but names go from top to bottom.
        let isDown = isX || scale.isNames
        (scale.start, scale.end) = isDown ? (0, length) : (length, 0)
        switch own.extent {
        case .padded(let first, let last)?: (scale.start, scale.end) = isDown ? (first, length - last) : (length - first, last)
        case .exact(let first, let last)?: (scale.start, scale.end) = (first, last)
        case nil: break
        }
        if case .automatic(_, true, _)? = own.domain { (scale.start, scale.end) = (scale.end, scale.start) }
        return scale
    }

    /// The scale of one axis, and the values that each of its `AxisMarks` marks.
    private func scale(_ items: [_ChartItem], isX: Bool, length: Double) -> (scale: Scale, marks: [[_Plotted]]) {
        let own = isX ? options.x : options.y
        var scale = stretched(Scale(), isX: isX, length)
        if let type = own.type { scale.type = type }
        var values = items.filter { $0.kind != .sector }.flatMap { (isX ? $0.x : $0.y).values }
        var (includesZero, isAutomatic): (Bool?, Bool) = (nil, true)
        switch own.domain {
        case .values(let ends)?: (values, isAutomatic) = (ends, false)
        case .automatic(let zero, _, let change)?:
            includesZero = zero
            change?(&values)
        case nil: break
        }
        let marks = own.marks ?? [AxisMarks()]
        if values.contains(where: { if case .name = $0 { true } else { false } }) {
            var seen: Set<String> = []
            scale.names = values.compactMap { if case .name(let name) = $0, seen.insert(name).inserted { name } else { nil } }
            scale = stretched(scale, isX: isX, length)
            return (scale, marks.map { ticks($0.values, scale, length, isX, low: scale.low, high: scale.high).values })
        }
        scale.isDate = values.contains { if case .date = $0 { true } else { false } }
        var amounts = values.compactMap(\.amount).filter(\.isFinite)
        if isAutomatic, !scale.isDate, includesZero ?? true { amounts.append(0) }
        (scale.low, scale.high) = (amounts.min() ?? 0, amounts.max() ?? 1)
        if scale.low == scale.high { scale.high = scale.low + 1 }
        if isAutomatic, !scale.isDate { widen(&scale, for: items, isX: isX, length) }
        let ends = (scale.low, scale.high)
        var lists: [[_Plotted]] = []
        for mark in marks {
            let found = ticks(mark.values, scale, length, isX, low: ends.0, high: ends.1, rounds: isAutomatic && own.visibility != .hidden)
            lists.append(found.values)
            guard isAutomatic, let round = found.round else { continue }
            (scale.low, scale.high) = (min(scale.low, round.0), max(scale.high, round.1))
        }
        return (scale, lists)
    }

    /// Annotations at the ends of bars get room inside the plot.
    private func widen(_ scale: inout Scale, for items: [_ChartItem], isX: Bool, _ length: Double) {
        let part = (scale.high - scale.low) / max(length, 1)
        var (low, high) = (scale.low, scale.high)
        for item in items where item.kind != .sector {
            let amounts = (isX ? item.x : item.y).values.compactMap(\.amount)
            guard let least = amounts.min(), let most = amounts.max() else { continue }
            for note in item.notes {
                let overflow = isX ? note.overflow.x : note.overflow.y
                guard overflow.kind == .automatic || overflow.kind == .padScale else { continue }
                let isBefore, isAfter: Bool
                switch note.position.kind {
                case .automatic, .top, .topLeading, .topTrailing: (isBefore, isAfter) = (false, !isX)
                case .bottom, .bottomLeading, .bottomTrailing: (isBefore, isAfter) = (!isX, false)
                case .leading: (isBefore, isAfter) = (isX, false)
                case .trailing: (isBefore, isAfter) = (false, isX)
                default: continue
                }
                guard isBefore || isAfter else { continue }
                let size = sizes.piece(note.content(AnnotationContext(targetSize: .zero))).size()
                let room = ((isX ? size.width : size.height) + (note.spacing ?? Usual.noteGap)) * part
                if isAfter { high = max(high, most + room) } else { low = min(low, least - room) }
            }
        }
        (scale.low, scale.high) = (low, high)
    }

    private func ticks(
        _ values: AxisMarkValues, _ scale: Scale, _ length: Double, _ isX: Bool, low: Double, high: Double, rounds: Bool = false
    ) -> (values: [_Plotted], round: (Double, Double)?) {
        if case .values(let own) = values.kind {
            return (own.filter { value in value.amount.map { $0 >= low && $0 <= high } ?? (scale.place(value) != nil) }, nil)
        }
        if let names = scale.names { return (names.map { .name($0) }, nil) }
        var wanted: Int?, least = 0.0
        if case .automatic(let own, let count) = values.kind { (least, wanted) = (own, count.map { max($0 - 1, 1) }) }
        if scale.isDate {
            var (step, calendar) = (wanted.map { DateStep.best(Date(timeIntervalSince1970: low), Date(timeIntervalSince1970: high), Double($0)) } ?? .automatic(Date(timeIntervalSince1970: low), Date(timeIntervalSince1970: high)), words.calendar)
            if case .dates(let unit, let count, let own) = values.kind { (step, calendar) = (DateStep(unit, count), own ?? calendar) }
            let around = step.marks(around: Date(timeIntervalSince1970: low), Date(timeIntervalSince1970: high), calendar).map(\.timeIntervalSince1970)
            let ends = (rounds && values.roundsLow == true ? around.first! : low, rounds && values.roundsHigh == true ? around.last! : high)
            return (around.filter { $0 >= ends.0 - 0.001 && $0 <= ends.1 + 0.001 }.map { .date($0) }, ends)
        }
        var step = niceStep(low, high, wanted ?? Usual.numbers, least: least)
        if case .step(let own) = values.kind, own > 0 { step = own }
        let (roundLow, roundHigh) = (rounds && values.roundsLow != false, rounds && values.roundsHigh != false)
        let found = multiples(of: step, low, high, roundLow: roundLow, roundHigh: roundHigh)
        return (found.map { .number($0) }, (roundLow ? found.first ?? low : low, roundHigh ? found.last ?? high : high))
    }

    // MARK: Axes

    private func side(_ found: (scale: Scale, marks: [[_Plotted]]), isX: Bool) -> Side {
        let own = isX ? options.x : options.y, (scale, lists) = found
        guard own.visibility != .hidden, !items.isEmpty else { return Side() }
        var side = Side()
        for (marks, values) in zip(own.marks ?? [AxisMarks()], lists) {
            let isAfter = isX ? marks.position.kind != .top : marks.position.kind != .leading
            var row = Side.Row(marks: marks, values: values, isAfter: isAfter), room = 0.0, ticks = 0.0
            let amounts = values.compactMap(\.amount), step = zip(amounts.dropFirst(), amounts).map { $0 - $1 }.min() ?? 86_400
            for (index, value) in values.enumerated() {
                let label = _AxisParts(_parts: [_AxisPart(kind: .label(.init(text: marks.text)))])
                let parts = marks.parts.map { $0(AxisValue(value: value, index: index, count: values.count))._parts }
                    ?? AxisGridLine(stroke: marks.stroke)._parts + label._parts
                for part in parts {
                    guard case .label(let options) = part.kind else {
                        row.lines.append((value, part))
                        if case .tick(let length) = part.kind { ticks = max(ticks, tick(length, row, isX)) }
                        continue
                    }
                    let view = options.content?() ?? Group(any: Text(verbatim: options.text?(value) ?? words.text(value, step: step)))
                    let piece = sizes.piece(Group(any: view.font(part.font ?? Usual.labelFont).foregroundStyle(part.style ?? AnyShapeStyle(Color.secondary)).unlisted()))
                    var size = piece.size(width: isX && scale.isNames ? scale.band : nil)
                    size = CGSize(width: size.width.rounded(.up), height: size.height.rounded(.up))
                    row.labels.append((value, part, options, piece, size))
                    room = max(room, isX ? size.height + (options.gaps.y ?? Usual.labelGap.y) : size.width + (options.gaps.x ?? Usual.labelGap.x))
                }
            }
            // Recorded: names on the y axis take no room beside the plot.
            room = !isX && scale.isNames ? 0 : isX ? max(room, ticks) : room + ticks
            row.ticks = ticks
            side.rows.append(row)
            if isAfter { side.after = max(side.after, room) } else { side.before = max(side.before, room) }
        }
        return side
    }

    private func tick(_ length: AxisTick.Length, _ row: Side.Row, _ isX: Bool) -> Double {
        switch length.kind {
        case .automatic: Usual.tick
        case .fixed(let own): own
        case .label(let more), .longest(let more): (row.labels.map { isX ? $0.size.height : $0.size.width }.max() ?? 0) + more
        }
    }

    /// Lines of names stand between them, unless they are centered.
    private func place(_ value: _Plotted, _ part: _AxisPart, _ scale: Scale) -> Double? {
        guard let place = scale.place(value) else { return nil }
        return scale.isNames && part.isCentered != true ? place - scale.band / 2 : place
    }

    private func lines(_ side: Side, _ scale: Scale, _ plot: CGRect, isX: Bool) -> [Group] {
        side.rows.flatMap { row in
            row.lines.flatMap { value, part -> [(Double, _AxisPart)] in
                guard let place = place(value, part, scale) else { return [] }
                // The last name has a line behind it as well.
                let isLast = scale.isNames && part.isCentered != true && value == scale.domain.last
                return isLast ? [(place, part), (place + scale.band, part)] : [(place, part)]
            }.map { place, part in
                var (from, to) = isX ? (plot.minY, plot.maxY) : (plot.minX, plot.maxX)
                if row.marks.parts == nil, isX, row.isAfter { to += side.after }
                if case .tick(let length) = part.kind {
                    let own = tick(length, row, isX)
                    (from, to) = row.isAfter ? (to, to + own) : (from - own, from)
                }
                let path = Path { path in
                    path.move(to: isX ? CGPoint(x: plot.minX + place, y: from) : CGPoint(x: from, y: plot.minY + place))
                    path.addLine(to: isX ? CGPoint(x: plot.minX + place, y: to) : CGPoint(x: to, y: plot.minY + place))
                }
                let style = part.style ?? AnyShapeStyle(Usual.gridColor)
                return Group(any: path.stroke(style, style: part.stroke ?? StrokeStyle(lineWidth: 1, dash: isX ? [3, 3] : [])).offset(x: Double(part.moved.width), y: Double(part.moved.height)))
            }
        }
    }

    /// Labels that would touch the one before them are left out.
    private func labels(_ side: Side, _ scale: Scale, _ plot: CGRect, _ all: CGSize, isX: Bool) -> [Group] {
        side.rows.flatMap { row in
            var last: CGRect?
            return row.labels.compactMap { value, part, options, piece, size -> Group? in
                guard let place = scale.place(value) else { return nil }
                let gap = (x: options.gaps.x ?? Usual.labelGap.x, y: options.gaps.y ?? Usual.labelGap.y)
                var frame = CGRect(origin: .zero, size: size)
                if isX {
                    // Numbers and dates stand behind their line, and one behind the end of the plot is left out.
                    let isMiddle = part.isCentered ?? scale.isNames, isBehind = !isMiddle && options.anchor == nil
                    let anchor = options.anchor?.x ?? (isMiddle ? 0.5 : 0)
                    frame.origin.x = plot.minX + place - size.width * anchor + (isBehind ? options.gaps.x ?? Usual.behind : 0)
                    if isBehind, options.collision.kind != .disabled, place > plot.width - 1 { return nil }
                    frame.origin.y = row.isAfter ? plot.maxY + gap.y : plot.minY - gap.y - size.height
                } else {
                    // Recorded: names stand inside the plot at its left, on the line above their band.
                    let isOnLine = scale.isNames && part.isCentered != true, gap = gap.x + row.ticks
                    frame.origin.x = scale.isNames ? plot.minX + gap : row.isAfter ? plot.maxX + gap : plot.minX - gap - size.width
                    frame.origin.y = plot.minY + place - (isOnLine ? scale.band / 2 : 0) - size.height * (options.anchor?.y ?? 0.5)
                }
                frame = frame.offsetBy(dx: part.moved.width, dy: part.moved.height)
                if options.collision.kind != .disabled, let last, last.intersects(frame.insetBy(dx: isX ? -(options.collision.spacing ?? 2) : 0, dy: 0)) { return nil }
                last = frame
                return isX && scale.isNames ? piece.view.placed(frame.insetBy(dx: -0.5, dy: 0)) : piece.placed(frame)
            }
        }
    }

    private func titles(_ titles: [AxisTitle], isX: Bool, _ room: inout CGRect) -> [Group] {
        titles.map { title in
            let piece = sizes.piece(Group(any: title.view.font(.caption).foregroundStyle(Color.secondary)))
            let size = piece.size(), position = title.position == .automatic ? (isX ? .bottom : .topTrailing) : title.position
            return piece.placed(beside(position, title.alignment, size, title.spacing ?? Usual.titleGap, &room))
        }
    }

    /// Takes room for a view at one side of the chart.
    private func beside(_ position: AnnotationPosition, _ alignment: Alignment?, _ size: CGSize, _ gap: Double, _ room: inout CGRect) -> CGRect {
        var frame = CGRect(origin: room.origin, size: size)
        let part: (x: Double, y: Double) = switch position.kind {
        case .topLeading, .bottomLeading: (0, 0)
        case .topTrailing, .bottomTrailing: (1, 0)
        default: (alignment.map(\.parts.x) ?? 0.5, alignment.map(\.parts.y) ?? 0.5)
        }
        switch position.kind {
        case .leading, .trailing:
            frame.origin.y = room.minY + (room.height - size.height) * part.y
            if position.kind == .trailing { frame.origin.x = room.maxX - size.width } else { room.origin.x += size.width + gap }
            room.size.width = max(1, room.width - size.width - gap)
        case .top, .topLeading, .topTrailing:
            frame.origin.x = room.minX + (room.width - size.width) * part.x
            room.origin.y += size.height + gap
            room.size.height = max(1, room.height - size.height - gap)
        case .overlay:
            frame.origin = CGPoint(x: room.midX - size.width / 2, y: room.midY - size.height / 2)
        default:
            frame.origin = CGPoint(x: room.minX + (room.width - size.width) * part.x, y: room.maxY - size.height)
            room.size.height = max(1, room.height - size.height - gap)
        }
        return frame
    }

    // MARK: Legend

    private func legend(_ looks: Looks, _ items: [_ChartItem], _ room: inout CGRect) -> (Group, CGRect)? {
        let own = options.legend
        guard own.visibility != .hidden else { return nil }
        let isBeside = own.position == .leading || own.position == .trailing
        let view: Group
        if let made = own.view {
            view = made
        } else {
            let symbols = items.contains { $0.symbolBy != nil }, names = looks.styles.domain.isEmpty ? looks.symbols.domain : looks.styles.domain
            guard !names.isEmpty, items.contains(where: { $0.styleBy != nil || $0.symbolBy != nil }) else { return nil }
            let entries = names.map { name in
                sizes.piece(Group(any: HStack(spacing: 5) {
                    (symbols ? looks.symbols[name] : nil).orCircle.filled(looks.styles[name] ?? AnyShapeStyle(Looks.colors[0]), CGSize(width: 8, height: 8))
                    Text(verbatim: words.text(name, step: 86_400)).font(Usual.legendFont).foregroundStyle(Color.secondary)
                }.fixedSize().unlisted()))
            }
            var rows: [[Int]] = [[]], width = 0.0
            for (index, entry) in entries.enumerated() {
                let own = entry.size().width
                if !rows.last!.isEmpty, isBeside || width + 8 + own > room.width { (rows, width) = (rows + [[]], 0) }
                width += (rows.last!.isEmpty ? 0 : 8) + own
                rows[rows.count - 1].append(index)
            }
            view = Group(any: VStack(alignment: .leading, spacing: 4) {
                ForEach(rows.indices, id: \.self) { row in
                    HStack(spacing: 8) { ForEach(rows[row], id: \.self) { index in entries[index].view } }
                }
            })
        }
        let piece = sizes.piece(view), size = piece.size(width: room.width)
        let position = own.position == .automatic ? .bottom : own.position
        let alignment = own.alignment ?? (isBeside ? .top : .leading)
        return (piece.view, beside(position, alignment, size, own.spacing ?? (isBeside ? Usual.besideGap : Usual.legendGap), &room))
    }

    // MARK: Beside the marks

    /// What checks find: a mark with an identifier or a label of its own.
    private func elements(_ marks: [PlacedMark], _ plot: CGRect) -> [Group] {
        marks.compactMap { mark in
            let item = mark.item
            guard !item.isUnlisted, item.identifier != nil || item.label != nil || item.value != nil else { return nil }
            var frame = mark.frame
            if let sector = mark.sector {
                let (angle, radius) = ((sector.start + sector.end) / 2, (sector.inner + sector.outer) / 2)
                frame = CGRect(x: plot.width / 2 + radius * cos(angle) - 4, y: plot.height / 2 + radius * sin(angle) - 4, width: 8, height: 8)
            }
            var view = Group(any: Color.clear.frame(width: max(Double(frame.width), 1), height: max(Double(frame.height), 1)))
            if let identifier = item.identifier { view = Group(any: view.accessibilityIdentifier(identifier)) }
            if let label = item.label { view = Group(any: view.accessibilityLabel(label)) }
            if let value = item.value { view = Group(any: view.accessibilityValue(value)) }
            return Group(any: view.position(x: Double(plot.minX + frame.midX), y: Double(plot.minY + frame.midY)))
        }
    }

    private func notes(_ marks: [PlacedMark], _ plot: CGRect, _ all: CGSize) -> [Group] {
        marks.flatMap { mark in
            mark.item.notes.map { note in
                var target = mark.frame.offsetBy(dx: plot.minX, dy: plot.minY)
                if let sector = mark.sector {
                    let (angle, radius) = ((sector.start + sector.end) / 2, (sector.inner + sector.outer) / 2)
                    target = CGRect(x: plot.midX + radius * cos(angle), y: plot.midY + radius * sin(angle), width: 0, height: 0)
                }
                let piece = sizes.piece(note.content(AnnotationContext(targetSize: target.size)))
                let size = piece.size(), gap = note.spacing ?? Usual.noteGap, part = note.alignment.parts
                var frame = CGRect(x: target.minX + (target.width - size.width) * part.x, y: target.minY + (target.height - size.height) * part.y, width: size.width, height: size.height)
                switch note.position.kind {
                case .overlay: break
                case .automatic where mark.sector != nil: break
                case .automatic, .top, .topLeading, .topTrailing: frame.origin.y = target.minY - gap - size.height
                case .bottom, .bottomLeading, .bottomTrailing: frame.origin.y = target.maxY + gap
                case .leading: frame.origin.x = target.minX - gap - size.width
                case .trailing: frame.origin.x = target.maxX + gap
                }
                switch note.position.kind {
                case .topLeading, .bottomLeading: frame.origin.x = target.minX - size.width
                case .topTrailing, .bottomTrailing: frame.origin.x = target.maxX
                default: break
                }
                func fits(_ strategy: AnnotationOverflowResolution.Strategy, _ usual: Bool) -> Bool { strategy.kind == .fit || strategy.kind == .automatic && usual }
                let whole = CGRect(origin: .zero, size: all)
                if fits(note.overflow.x, note.position != .overlay) {
                    let box = note.overflow.x.boundary.kind == .plot ? plot : whole
                    frame.origin.x = max(box.minX, min(frame.minX, box.maxX - size.width))
                }
                if fits(note.overflow.y, false) {
                    let box = note.overflow.y.boundary.kind == .chart ? whole : plot
                    frame.origin.y = max(box.minY, min(frame.minY, box.maxY - size.height))
                }
                return piece.placed(frame)
            }
        }
    }
}

extension Alignment {
    var parts: (x: Double, y: Double) {
        let x = switch horizontal {
        case .leading: 0.0
        case .center: 0.5
        case .trailing: 1.0
        }
        let y = switch vertical {
        case .top, .firstTextBaseline: 0.0
        case .center: 0.5
        case .bottom, .lastTextBaseline: 1.0
        }
        return (x, y)
    }
}
private extension Optional where Wrapped == AnyChartSymbolShape {
    var orCircle: AnyChartSymbolShape { self ?? AnyChartSymbolShape(BasicChartSymbolShape.circle) }
}
