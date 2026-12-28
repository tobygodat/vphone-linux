import FoundationEssentials

/// Sizes and places views while the app runs, by the rules of layout.py, to find the rows in view. Widths of text leave out
/// kerning and are estimates outside ASCII. Only apps with a list, lazy stack or scroll reader link this file.
struct Size {
    var width, height: Double
}

struct Box {
    var x, y, width, height: Double

    func intersection(_ other: Box) -> Box {
        let (left, top) = (max(x, other.x), max(y, other.y))
        return Box(x: left, y: top, width: max(0, min(x + width, other.x + other.width) - left),
                   height: max(0, min(y + height, other.y + other.height) - top))
    }
}

/// The font and style that views take from the ones around them.
struct Typeface {
    var font: Font?
    var isBold: Bool?
    var style: ButtonLook?
    var isInRow = false
    var exactWeight: Font.Weight?
    /// What modifiers such as `lineLimit` set for the texts inside.
    var settings: [String: String] = [:]
    /// How to draw symbols.
    var look: SymbolLook?
    /// How much `minimumScaleFactor` shrinks the text.
    var scale = 1.0
    /// The Dynamic Type size, where an app chose one.
    var typeSize: String?

    /// Takes what a node sets for itself and the views in it.
    mutating func take(_ node: Node) {
        if let font = node.font { self.font = font }
        if node.bold != nil || node.weight != nil { exactWeight = node.weight }
        isBold = node.bold ?? isBold
        style = node.style ?? style
        typeSize = node.typeSize ?? typeSize
        if let look = node.look as? SymbolLook { self.look = self.look.map { look.inside($0) } ?? look }
        for setting in node.text { settings[setting.key] = setting.value }
    }
    func number(_ key: String) -> Double? { settings[key].flatMap { Double($0) } }
    func name(_ key: String) -> String? { settings[key].map { String($0.dropFirst().dropLast()) } }
    /// The fewest and most lines.
    var limits: (Int?, Int?) {
        guard let parts = settings["lines"]?.dropFirst().dropLast().split(separator: ","), parts.count == 2 else { return (nil, nil) }
        return (Int(parts[0]), Int(parts[1]))
    }
    var design: Font.Design {
        if let font, font.design != .default { return font.design }
        return name("design").flatMap { Font.Design(rawValue: $0) } ?? .default
    }

    /// The size of the letters, and the distance between the baselines of a text style.
    private var measures: (size: Double, pitch: Double?) {
        let style = font.flatMap { Font.TextStyle(rawValue: $0.rawValue) } ?? .body
        let own = font?.exact?.size ?? style.size
        if let font, font.name != nil {
            guard let typeSize, let scaling = font.scaling else { return (own, nil) }
            return ((own * scaling.scaled(typeSize).pitch / scaling.lines[3] + 0.5).rounded(.down), nil)
        }
        guard own == style.size else { return (own, nil) }
        return typeSize.map { style.scaled($0) } ?? (own, style.lines[3])
    }

    var size: Double { measures.size * scale }
    /// Bold text keeps a font that is heavier.
    var weight: Double {
        if let exactWeight { return Double(exactWeight.rawValue) }
        let own = font?.exact.map { Double($0.weight.rawValue) } ?? (font?.rawValue == "headline" ? 700 : 400)
        return isBold == true ? max(own, 700) : own
    }
    /// The distance between baselines. Text styles keep lines further apart than other fonts of the same size.
    var pitch: Double {
        let spacing = number("lineSpacing") ?? 0
        return spacing == 0 ? ownPitch : max(ownPitch, roundedUp(size * 1.19336) + spacing)
    }
    private var ownPitch: Double { (scale == 1 ? measures.pitch : nil) ?? size * 1.19336 }
    func height(_ lines: Int) -> Double { roundedUp(size * 1.19336 + Double(lines - 1) * pitch) }
}

private func roundedUp(_ value: Double) -> Double { ((value * 3 - 1e-6).rounded(.up)) / 3 }

/// The value at a place between known points, or that of the nearest one outside them.
private func between(_ points: [(Double, Double)], _ at: Double) -> Double {
    guard let after = points.firstIndex(where: { $0.0 >= at }) else { return points.last!.1 }
    guard after > 0 else { return points[0].1 }
    let ((low, first), (high, second)) = (points[after - 1], points[after])
    return first + (second - first) * (at - low) / (high - low)
}

/// The widths of the characters of one font.
final class Ruler {
    private var ascii: [Double] = []
    private let em: Double

    init(_ face: Typeface) {
        em = face.size
        let spacing = between(advanceSpacing, em) * em
        if face.design == .monospaced {
            ascii = Array(repeating: advanceMonospaced * em, count: 95)
            return
        }
        let (weight, scale) = (face.weight, between(advanceScale, face.weight) * em / advanceEm)
        ascii = (0..<95).map { index in
            let wide = between(advanceWeights.indices.map { (advanceWeights[$0], Double(advances[$0][index])) }, weight)
            return wide * scale + spacing + (16..<26 ~= index ? advanceDigit * em : 0)
        }
    }

    func width(_ character: Unicode.Scalar) -> Double {
        switch character.value {
        case 32..<127: ascii[Int(character.value) - 32]
        case 0x300..<0x370, 0x200B..<0x2010, 0xFE00..<0xFE10, 0x1F3FB..<0x1F400: 0
        case 0x2E80..<0xFE00, 0xFF00..<0xFF61, 0x20000..<0x40000: 0.973 * em
        case 0x1F000..<0x20000: 1.338 * em
        default: ascii[78]
        }
    }

    /// The width of the longest line and the number of lines of texts that follow each other. Spaces at the end of a line count,
    /// but never cause a new one, so a line can be wider than the room.
    static func lines(_ texts: [(title: String, ruler: Ruler, spacing: Double)], room: Double) -> (Double, Int) {
        var (widest, count) = (0.0, 0)
        let all = texts.flatMap { text in text.title.unicodeScalars.map { ($0, text.ruler.width($0) + text.spacing) } }
        for paragraph in all.split(omittingEmptySubsequences: false, whereSeparator: { $0.0 == "\n" }) {
            let characters = paragraph.map(\.0), widths = paragraph.map(\.1)
            // The line so far, up to the last place where it may break, and the word after that.
            var (line, word, gap) = (0.0, 0.0, 0.0)
            count += 1
            func endWord() {
                if word > 0 {
                    if line > 0, line + word > room + 0.01 {
                        widest = max(widest, line)
                        (line, count) = (0, count + 1)
                    }
                    line += word
                }
                line += gap
                (word, gap) = (0, 0)
            }
            for (index, character) in characters.enumerated() {
                let wide = widths[index]
                if character == " " || character == "\t" {
                    gap += wide
                    continue
                }
                if gap > 0 || breaks(characters, before: index) { endWord() }
                if word + wide > room + 0.01, word > 0 {
                    // A word longer than the room breaks anywhere.
                    endWord()
                    widest = max(widest, line)
                    (line, count) = (0, count + 1)
                }
                word += wide
            }
            endWord()
            widest = max(widest, line)
        }
        return (roundedUp(widest), count)
    }

    private static func breaks(_ text: [Unicode.Scalar], before index: Int) -> Bool {
        guard index > 0 else { return false }
        let (last, next) = (text[index - 1], text[index])
        func isWide(_ character: Unicode.Scalar) -> Bool { 0x3041..<0xA000 ~= character.value }
        if isWide(last), isWide(next) { return true }
        guard next.properties.isAlphabetic || next.properties.numericType != nil else { return false }
        if last == "/" || last == "?" { return true }
        guard last == "-", next.properties.isAlphabetic, index > 1 else { return false }
        // Only the hyphen of a word with one.
        let before = text[..<(index - 1)].reversed().prefix { $0.properties.isAlphabetic || $0.properties.numericType != nil }.count
        let after = text[index...].prefix { $0.properties.isAlphabetic }.count
        let start = index - 2 - before, end = index + after
        return before > 0 && (start < 0 || text[start] != "-") && (end >= text.count || text[end] != "-")
    }
}

/// What stands at the top or bottom of a view, which decides the usual gap to the one above or below it. Views side by side can
/// have several kinds, and a spacer has none.
struct EdgeKind: OptionSet {
    let rawValue: Int
    /// `symbol` is one without a frame of its own.
    static let text = EdgeKind(rawValue: 1), symbol = EdgeKind(rawValue: 2), box = EdgeKind(rawValue: 4)

    /// The largest gap of a pair. Two boxes count only when there is no other pair.
    static func gap(_ above: EdgeKind, _ below: EdgeKind) -> Double {
        if above.isEmpty || below.isEmpty { return 0 }
        if above == .box, below == .box { return 8 }
        let pairs: [(EdgeKind, EdgeKind, Double)] = [
            (.text, .box, 10.66), (.box, .text, 6.43), (.symbol, .box, 3), (.text, .text, 2), (.box, .symbol, 2),
        ]
        return pairs.first { above.contains($0.0) && below.contains($0.1) }?.2 ?? 0
    }
    /// The top and bottom of views that stand side by side or on each other.
    @MainActor static func together(_ children: [Sized]) -> (EdgeKind, EdgeKind) {
        children.isEmpty ? (.box, .box) : children.reduce(([], [])) { ($0.0.union($1.ends.0), $0.1.union($1.ends.1)) }
    }
}

extension Optional where Wrapped == Cell {
    func has(_ id: AnyHashable) -> Bool {
        var cell = self
        while let found = cell {
            if found.id == id { return true }
            cell = found.outer
        }
        return false
    }
}

protocol RowMeasuring {
    @MainActor func box(_ node: Node, _ face: Typeface, in measurer: Measurer) -> Sized
}

protocol RowPlacement {}

/// A view with a size for each proposal. nil in a proposal asks for the ideal size.
@MainActor class Sized {
    var priority = 0.0
    var ends = (EdgeKind.box, EdgeKind.box)
    private var known: [[Double?]: Size] = [:]

    func measure(_ width: Double?, _ height: Double?) -> Size { Size(width: width ?? 10, height: height ?? 10) }
    func place(_ x: Double, _ y: Double, _ width: Double?, _ height: Double?, in scene: Scenery) {}

    /// From the top to the baseline of the first or last text inside, or nil without one.
    func baseline(_ width: Double?, _ height: Double?, last: Bool) -> Double? { nil }

    /// Whether this view or one inside has a guide of the app's own.
    var isGuided: Bool { false }
    /// Where the app put a line of this view, from the top or the leading edge. nil without a guide for it.
    func guide(_ line: Line, _ isAcross: Bool, _ width: Double?, _ height: Double?) -> Double? { nil }

    final func line(_ line: Line, _ isAcross: Bool, _ width: Double?, _ height: Double?) -> Double {
        if isGuided, let place = guide(line, isAcross, width, height) { return place }
        if let own = line.own { return own.place(in: self, width, height) }
        let size = size(width, height), long = isAcross ? size.width : size.height
        return switch line.number {
        case 0, 3, 7: 0
        case 1: long / 2
        case Line.first.number: baseline(width, height, last: false) ?? long
        case Line.last.number: baseline(width, height, last: true) ?? long
        default: long
        }
    }

    /// The IDs of the node, for a scroll reader that looks for one.
    var cell: Cell?

    final func put(_ x: Double, _ y: Double, _ width: Double?, _ height: Double?, in scene: Scenery) {
        if let id = scene.sought, scene.target == nil, cell.has(id), let scroll = scene.seeker {
            let own = size(width, height)
            scene.target = (scroll, Box(x: x, y: y, width: own.width, height: own.height), true)
        }
        place(x, y, width, height, in: scene)
    }

    final func size(_ width: Double?, _ height: Double?) -> Size {
        let key = [width, height]
        if let size = known[key] { return size }
        let size = measure(width, height)
        known[key] = size
        return size
    }

    /// Where a view starts in a box, so that their lines meet. `host` is the view that the box belongs to, if it may have guides.
    fileprivate func start(
        _ child: Sized, in own: Size, _ width: Double?, _ height: Double?, _ alignment: Alignment, by host: Sized? = nil
    ) -> (Double, Double) {
        let size = child.size(width, height)
        func start(_ line: Line, _ isAcross: Bool, _ spare: Double, _ part: Double) -> Double {
            guard child.isGuided || host?.isGuided == true || line.own != nil else { return spare * part }
            return (host ?? BlankBox(own)).line(line, isAcross, own.width, own.height) - child.line(line, isAcross, width, height)
        }
        return (start(alignment.horizontal.line, true, own.width - size.width, alignment.part.0),
                start(alignment.vertical.line, false, own.height - size.height, alignment.part.1))
    }
    fileprivate func center(_ child: Sized, in box: Box, _ width: Double?, _ height: Double?, _ alignment: Alignment, _ scene: Scenery,
                            by host: Sized? = nil) {
        let start = start(child, in: Size(width: box.width, height: box.height), width, height, alignment, by: host)
        child.put(box.x + start.0, box.y + start.1, width, height, in: scene)
    }
}

/// What `place` finds: the scroll views on screen, each with its part in view.
@MainActor final class Scenery {
    /// The screen of an iPhone 17 Pro, and what its bars leave.
    static let screen = Box(x: 0, y: 0, width: 402, height: 874)
    /// The top of the keyboard, as recorded in KeyboardScrolls. A bar above it takes 14 points more.
    static let keyboard = 546.0
    /// The size offered to a view that is drawn outside the screen, while it is.
    static var offer: (width: Double?, height: Double?)?
    fileprivate(set) var safe = Box(x: 0, y: 62, width: 402, height: 778)
    /// The safe area without the bars of the screen.
    fileprivate(set) var room = Box(x: 0, y: 62, width: 402, height: 778)
    /// The views with a name around the one being placed.
    var spaces: [(name: AnyHashable, box: Box)] = []
    /// Whether a view that wants to know its place has another one than before.
    var hasMoved = false

    fileprivate(set) var clip = screen
    /// The length of the scroll view around, by which a lazy stack builds more on each side.
    fileprivate(set) var length = (width: screen.width, height: screen.height)
    var scrolls: [ScrollBox] = []
    /// The view beside a bar of `safeAreaInset`, and the same with what a scroll view shows under the bar.
    fileprivate var under: (view: Box, all: Box)?
    /// What the bars of the screen or the margins of the scroll view around leave.
    var container = (width: screen.width, height: 778.0)
    var holdings: [any RowPlacement] = []
    let sought: AnyHashable?
    /// The only scroll view to look for it in.
    private let within: ScrollSpot?
    var target: (scroll: ScrollBox, box: Box, isExact: Bool)?
    /// The scroll views of the screen in front.
    private(set) var front: [ScrollBox] = []
    private(set) var roof = 0.0
    /// The top of the keyboard, if a field has it.
    private(set) var keyboard: Double?
    /// Where the view is that a popover points at.
    fileprivate var anchor: Box?

    /// Whether views hear where they are. Scrolling places the screen several times before it is right.
    let tells: Bool

    init(_ nodes: [Node], finding id: AnyHashable?, in within: ScrollSpot? = nil, tells: Bool = false) {
        (sought, self.within, self.tells) = (id, within, tells)
        show(nodes)
    }

    /// Places a screen, and those behind it.
    private func show(_ nodes: [Node], isFront: Bool = true) {
        let presentation = nodes.first?.presentation
        if let presentation, presentation.style == .popover {
            anchor = nil
            show(presentation.backdrop, isFront: false)
            let count = scrolls.count
            pop(nodes[0].children ?? [])
            if isFront { front = Array(scrolls[count...]) }
            return
        }
        if presentation == nil || presentation!.style == .sheet || presentation!.style == .cover {
            let measurer = Measurer(isInSheet: presentation?.style == .sheet)
            let root = measurer.stack(presentation == nil ? nodes : nodes[0].children ?? [], Typeface())
            if presentation?.style == .sheet {
                let below = presentation!.backdrop.first
                let isOverSheet = below?.presentation?.style == .sheet && (below?.sheetOptions?.detent?.height ?? 812) >= 812
                roof = Self.screen.height - min(isOverSheet ? 802 : 812, nodes[0].sheetOptions?.detent?.height ?? 812)
                safe = Box(x: 0, y: roof, width: 402, height: 840 - roof)
            } else { (roof, safe) = (0, Box(x: 0, y: 62, width: 402, height: 778)) }
            keyboard = nil
            if measurer.isTyping {
                keyboard = Self.keyboard
                safe.height = Self.keyboard - (measurer.hasKeyboardBar ? 14 : 0) - safe.y
            }
            (room, spaces) = (safe, [])
            let offer = Self.offer ?? (safe.width, safe.height), size = root.size(offer.width, offer.height)
            if Self.offer != nil {
                safe = Box(x: 0, y: 0, width: size.width, height: size.height)
                room = safe
            }
            root.put(safe.x + (safe.width - size.width) / 2, safe.y + (safe.height - size.height) / 2, offer.width, offer.height, in: self)
        }
        if isFront { front = scrolls }
        if let presentation { show(presentation.backdrop, isFront: false) }
    }

    /// The scroll view being placed, if it is one to look in.
    var seeker: ScrollBox? { scrolls.last { $0.isPlacing }.flatMap { within == nil || $0.spot === within ? $0 : nil } }

    /// Places a popover above the view it points at, or else below or beside it. `pop` in `layout.py` does the same.
    private func pop(_ nodes: [Node]) {
        let root = Measurer(isInSheet: false).stack(nodes, Typeface()), screen = Box(x: 0, y: 62, width: 402, height: 778)
        let anchor = anchor ?? Box(x: screen.width / 2, y: screen.y, width: 0, height: 0)
        let above = anchor.y - 13 - screen.y, below = screen.y + screen.height - anchor.y - anchor.height - 13
        var size = root.size(nil, nil)
        if size.width > screen.width - 20 { size = root.size(screen.width - 20, nil) }
        let own = size.height
        size.height = max(own, 68)
        let middle = anchor.x + anchor.width / 2, edge = screen.width - 10
        var x = max(10, min(middle - size.width / 2, edge - size.width)), y: Double
        let right = anchor.x + anchor.width + 13, left = anchor.x - 13 - size.width
        let points = min(middle - x, x + size.width - middle) >= min(34, size.width / 2) - 0.01
        if !(points && max(above, below) >= size.height), size.height <= screen.height, right + size.width <= edge || left >= 10 {
            x = right + size.width <= edge ? right : left
            y = max(screen.y, min(anchor.y + (anchor.height - size.height) / 2, screen.y + screen.height - size.height))
        } else {
            let isAbove = above >= size.height || above >= below
            size.height = min(size.height, max(isAbove ? above : below, 0))
            y = isAbove ? anchor.y - 13 - size.height : anchor.y + anchor.height + 13
        }
        safe = Box(x: x, y: y, width: size.width, height: size.height)
        (roof, room, spaces, clip, length) = (safe.y, safe, [], Self.screen, (Self.screen.width, Self.screen.height))
        let high = min(own, size.height)
        root.put(safe.x, safe.y + (size.height - high) / 2, size.width, high, in: self)
    }

    /// The box, continued to the edge of the screen where it touches the safe area.
    func bleed(_ box: Box) -> Box {
        let top = abs(box.y - safe.y) < 0.5 ? roof : box.y
        let bottom = abs(box.y + box.height - safe.y - safe.height) < 1 ? Self.screen.height : box.y + box.height
        return Box(x: box.x, y: top, width: box.width, height: bottom - top)
    }
}

/// The box around an aligned view, for the usual place of a line in it.
private final class BlankBox: Sized {
    let own: Size
    init(_ own: Size) { self.own = own }
    override func measure(_ width: Double?, _ height: Double?) -> Size { own }
}

/// A view that was already offered its room.
private final class OfferedBox: Sized {
    let view: Sized, width, height: Double?
    init(_ view: Sized, _ width: Double?, _ height: Double?) { (self.view, self.width, self.height) = (view, width, height) }
    override var isGuided: Bool { view.isGuided }
    override func measure(_: Double?, _: Double?) -> Size { view.size(width, height) }
    override func baseline(_: Double?, _: Double?, last: Bool) -> Double? { view.baseline(width, height, last: last) }
    override func guide(_ line: Line, _ isAcross: Bool, _: Double?, _: Double?) -> Double? { view.guide(line, isAcross, width, height) }
}

private final class SpacerBox: Sized {
    let isRow: Bool?, least: Double
    init(_ isRow: Bool?, _ least: Double) {
        (self.isRow, self.least) = (isRow, least)
        super.init()
        priority = -.infinity
        ends = ([], [])
    }
    override func measure(_ width: Double?, _ height: Double?) -> Size {
        Size(width: isRow == false ? 0 : max(least, width ?? 0), height: isRow == true ? 0 : max(least, height ?? 0))
    }
}

private final class DividerBox: Sized {
    let isRow: Bool
    init(_ isRow: Bool) { self.isRow = isRow }
    override func measure(_ width: Double?, _ height: Double?) -> Size {
        isRow ? Size(width: 1 / 3, height: height ?? 10) : Size(width: width ?? 10, height: 1 / 3)
    }
}

private final class CircleBox: Sized {
    override func measure(_ width: Double?, _ height: Double?) -> Size {
        let side = min(width ?? 10, height ?? 10)
        return Size(width: side, height: side)
    }
}

private final class ImageBox: Sized {
    let own: Size, stretches: Bool, base: Double?
    init(_ own: Size, stretches: Bool, base: Double? = nil, edge: EdgeKind = .box) {
        (self.own, self.stretches, self.base) = (own, stretches, base)
        super.init()
        ends = (edge, edge)
    }
    override func baseline(_ width: Double?, _ height: Double?, last: Bool) -> Double? { base }
    override func measure(_ width: Double?, _ height: Double?) -> Size {
        stretches ? Size(width: width ?? own.width, height: height ?? own.height) : own
    }
}

final class TextBox: Sized {
    typealias Run = (title: String, face: Typeface, icon: Icon?)
    private let runs: [Run], limits: (Int?, Int?), least: Double
    /// The face with the largest font, which decides the height of the lines.
    private let face: Typeface
    private let (lift, drop): (Double, Double)
    private let measurer: Measurer

    /// A symbol or picture in a line, and what of it is above the letters' line and below.
    struct Icon {
        static let mark = "\u{FFFC}"
        let width, up, down: Double
        init(_ size: Size, isFile: Bool, _ font: Double) {
            width = size.width
            up = isFile ? size.height : size.height / 2 + 0.352 * font
            // SymbolRows has a line that is a point higher than its text and its star need at 17 points.
            down = size.height - up + (isFile ? 0 : font / 17)
        }
    }

    /// How much higher the icons make a line, above and below.
    private func more(_ face: Typeface) -> (Double, Double) {
        let up = face.size * 0.951, down = face.height(1) - up
        return runs.reduce((0.0, 0.0)) { more, run in
            guard let icon = run.icon else { return more }
            return (max(more.0, icon.up * face.scale - up), max(more.1, icon.down * face.scale - down))
        }
    }

    init(_ runs: [Run], _ face: Typeface, limit: Int?, in measurer: Measurer) {
        (self.runs, self.measurer) = (runs, measurer)
        limits = limit == nil ? face.limits : (nil, limit)
        least = face.number("minimumScale") ?? 1
        let offsets = runs.map { $0.face.number("baselineOffset") ?? 0 }
        (lift, drop) = (max(0, offsets.max() ?? 0), max(0, -(offsets.min() ?? 0)))
        var largest = runs.reduce(runs[0].face) { $1.face.size > $0.size ? $1.face : $0 }
        largest.settings["lineSpacing"] = face.settings["lineSpacing"]
        self.face = largest
        super.init()
        ends = (.text, .text)
    }

    private func height(_ lines: Int, _ face: Typeface) -> Double {
        guard runs.contains(where: { $0.icon != nil }) else { return face.height(lines) + lift + drop }
        let more = more(face)
        return ((face.height(lines) + more.0 + more.1) * 3 - 1e-6).rounded(.up) / 3 + lift + drop
    }

    /// The size at one scale, the number of lines, and whether some had to be left out.
    private func attempt(_ scale: Double, _ room: Double, _ height: Double?) -> (width: Double, lines: Int, face: Typeface, isCut: Bool) {
        var face = face
        face.scale = scale
        let (wide, count) = Ruler.lines(runs.map { run in
            var face = run.face
            face.scale = scale
            if let icon = run.icon { return (Icon.mark, measurer.ruler(face), icon.width * scale - measurer.ruler(face).width("\u{FFFC}")) }
            return (run.title, measurer.ruler(face), face.number("tracking") ?? face.number("kerning") ?? 0)
        }, room: room)
        var most = limits.1 ?? .max
        if let height, height < 1e6 { most = min(most, max(1, Int((height + 0.5 - self.height(1, face)) / face.pitch) + 1)) }
        return (wide, min(count, most), face, count > most)
    }

    private func fit(_ width: Double?, _ height: Double?) -> (width: Double, lines: Int, face: Typeface, isCut: Bool) {
        let room = width.map { max(0, $0) } ?? .infinity
        var best = attempt(1, room, height)
        guard best.isCut, least < 1 else { return best }
        var (low, high) = (least, 1.0)
        best = attempt(low, room, height)
        guard !best.isCut else { return best }
        for _ in 0..<8 {
            let middle = (low + high) / 2, tried = attempt(middle, room, height)
            if tried.isCut { high = middle } else { (low, best) = (middle, tried) }
        }
        return best
    }

    override func measure(_ width: Double?, _ height: Double?) -> Size {
        let best = fit(width, height)
        return Size(width: width.map { min(best.width, max($0, best.face.size * 0.2)) } ?? best.width,
                    height: self.height(max(best.lines, limits.0 ?? 1), best.face))
    }

    override func baseline(_ width: Double?, _ height: Double?, last: Bool) -> Double? {
        let best = fit(width, height)
        return best.face.size * 0.951 + lift + more(best.face).0 + (last ? Double(best.lines - 1) * best.face.pitch : 0)
    }
}

/// The bar of a progress view.
private final class BarBox: Sized {
    let high: Double
    init(_ high: Double = 4) { self.high = high }
    override func measure(_ width: Double?, _ height: Double?) -> Size { Size(width: width ?? 100, height: high) }
}

private final class SliderBox: Sized {
    override func measure(_ width: Double?, _ height: Double?) -> Size { Size(width: width ?? 0, height: 31) }
}

/// A symbol and a title in a button.
private final class PairBox: Sized {
    let label: Sized, icon: Size
    init(_ label: Sized, _ icon: Size) {
        (self.label, self.icon) = (label, icon)
        super.init()
        ends = (.text, .text)
    }
    override func measure(_ width: Double?, _ height: Double?) -> Size {
        let own = label.size(width.map { max(0, $0 - icon.width - 8) }, height)
        return Size(width: own.width + icon.width + 8, height: max(own.height, icon.height))
    }
    override func baseline(_ width: Double?, _ height: Double?, last: Bool) -> Double? {
        let room = width.map { max(0, $0 - icon.width - 8) }
        return label.baseline(room, height, last: last).map { (size(width, height).height - label.size(room, height).height) / 2 + $0 }
    }
}

/// A closed picker: the chosen value, and in a row the title before it.
private final class ChoiceBox: Sized {
    let title: Sized?, value: Sized, icon: Sized?, isIconOnly: Bool, arrows: Double, pad: (Double, Double)
    init(_ title: Sized?, _ value: Sized, icon: Sized?, isIconOnly: Bool, isMenu: Bool) {
        (self.title, self.value, self.icon, self.isIconOnly, arrows) = (title, value, icon, isIconOnly, isMenu ? 49.0 / 3 : 0)
        pad = title == nil && isMenu ? (12, 7) : (0, 0)
    }
    override func measure(_ width: Double?, _ height: Double?) -> Size {
        let own = value.size(nil, nil), text = isIconOnly ? 0 : own.width
        let wide = text + (icon.map { $0.size(nil, nil).width + 7 } ?? 0) + arrows + 2 * pad.0, name = title?.size(nil, nil)
        return Size(width: name.map { max(wide + 8 + $0.width, width ?? 0) } ?? wide, height: max(own.height + 2 * pad.1, name?.height ?? 0))
    }
}

/// The options of a picker side by side or on a wheel, which share the width they get.
private final class OptionsBox: Sized {
    let ideal, height: Double
    init(ideal: Double, height: Double) { (self.ideal, self.height) = (ideal, height) }
    override func measure(_ width: Double?, _ height: Double?) -> Size { Size(width: width ?? ideal, height: self.height) }
}

/// The page on show, in the middle of all the room.
private final class PageBox: Sized {
    let page: Sized
    init(_ page: Sized) { self.page = page }
    override func measure(_ width: Double?, _ height: Double?) -> Size {
        let own = page.size(width, height)
        return Size(width: width ?? own.width, height: height ?? own.height)
    }
    override func place(_ x: Double, _ y: Double, _ width: Double?, _ height: Double?, in scene: Scenery) {
        let own = size(width, height)
        center(page, in: Box(x: x, y: y, width: own.width, height: own.height), own.width, own.height, .center, scene)
    }
}

private final class ToggleBox: Sized {
    let label: Sized, isUnlabeled: Bool, least: Double
    init(_ label: Sized, isUnlabeled: Bool, isInRow: Bool) { (self.label, self.isUnlabeled, least) = (label, isUnlabeled, isInRow ? 22 : 28) }
    override func measure(_ width: Double?, _ height: Double?) -> Size {
        if isUnlabeled { return Size(width: 62, height: least) }
        let own = label.size(width.map { max(0, $0 - 70) }, nil)
        return Size(width: width ?? own.width + 70, height: max(least, own.height))
    }
    override func baseline(_ width: Double?, _ height: Double?, last: Bool) -> Double? {
        let own = size(width, height), room = max(0, own.width - 70)
        return label.baseline(room, nil, last: last).map { (own.height - label.size(room, nil).height) / 2 + $0 }
    }
}

private final class FieldBox: Sized {
    let label: Sized, pad: Double, form: FieldForm?, isEmpty: Bool
    init(_ label: Sized, _ pad: Double, _ form: FieldForm?, isEmpty: Bool) { (self.label, self.pad, self.form, self.isEmpty) = (label, pad, form, isEmpty) }
    override func measure(_ width: Double?, _ height: Double?) -> Size {
        let wide = width ?? label.size(nil, nil).width + 2 * pad
        var high = max(22, (label.size(nil, nil).height - 1e-6).rounded(.up))
        switch form {
        case .editor: return Size(width: wide, height: height ?? label.size(max(1, wide - 10), nil).height + 16)
        case .search: return Size(width: wide, height: height ?? 44)
        case .secure: if pad == 0 { high = isEmpty ? 21 : label.size(nil, nil).height }
        case .tall: high = label.size(wide - 2 * pad, nil).height + 5.0 / 3
        case nil: break
        }
        return Size(width: wide, height: high + (pad == 0 ? 0 : 12))
    }
    override func baseline(_ width: Double?, _ height: Double?, last: Bool) -> Double? {
        label.baseline(nil, nil, last: false).map { (size(width, height).height - label.size(nil, nil).height) / 2 + $0 }
    }
}

/// A view that proposes something of its own to the one inside, and puts it somewhere in its box.
class Around: Sized {
    let child: Sized
    var alignment = Alignment.topLeading
    init(_ child: Sized) {
        self.child = child
        super.init()
        (priority, ends) = (child.priority, child.ends)
    }
    func inner(_ width: Double?, _ height: Double?) -> (Double?, Double?) { (width, height) }
    override func measure(_ width: Double?, _ height: Double?) -> Size {
        let (width, height) = inner(width, height)
        return child.size(width, height)
    }
    override func place(_ x: Double, _ y: Double, _ width: Double?, _ height: Double?, in scene: Scenery) {
        let own = size(width, height), (w, h) = inner(width, height)
        center(child, in: Box(x: x, y: y, width: own.width, height: own.height), w, h, alignment, scene)
    }
    /// Where the child starts.
    func start(_ width: Double?, _ height: Double?) -> (Double, Double) {
        let (w, h) = inner(width, height)
        return start(child, in: size(width, height), w, h, alignment)
    }
    override var isGuided: Bool { child.isGuided }
    override func guide(_ line: Line, _ isAcross: Bool, _ width: Double?, _ height: Double?) -> Double? {
        let (w, h) = inner(width, height)
        return child.guide(line, isAcross, w, h).map { $0 + (isAcross ? start(width, height).0 : start(width, height).1) }
    }
    override final func baseline(_ width: Double?, _ height: Double?, last: Bool) -> Double? {
        let (w, h) = inner(width, height)
        return child.baseline(w, h, last: last).map { $0 + start(width, height).1 }
    }
}

private final class PaddingBox: Around {
    let top, leading, bottom, trailing: Double
    init(_ child: Sized, _ edges: [Double]) {
        (top, leading, bottom, trailing) = (edges[0], edges[1], edges[2], edges[3])
        super.init(child)
        if top != 0 { ends.0 = .box }
        if bottom != 0 { ends.1 = .box }
    }
    override func inner(_ width: Double?, _ height: Double?) -> (Double?, Double?) {
        (width.map { max(0, $0 - leading - trailing) }, height.map { max(0, $0 - top - bottom) })
    }
    override func measure(_ width: Double?, _ height: Double?) -> Size {
        let own = super.measure(width, height)
        return Size(width: max(0, own.width + leading + trailing), height: max(0, own.height + top + bottom))
    }
    override func place(_ x: Double, _ y: Double, _ width: Double?, _ height: Double?, in scene: Scenery) {
        let (w, h) = inner(width, height)
        child.put(x + leading, y + top, w, h, in: scene)
    }
    override func start(_ width: Double?, _ height: Double?) -> (Double, Double) { (leading, top) }
}

private final class FrameBox: Around {
    let width, height: Double?
    init(_ child: Sized, _ width: Double?, _ height: Double?, _ alignment: Alignment) {
        (self.width, self.height) = (width, height)
        super.init(child)
        self.alignment = alignment
        if height != nil { ends = (.box, .box) }
    }
    override func inner(_ width: Double?, _ height: Double?) -> (Double?, Double?) { (self.width ?? width, self.height ?? height) }
    override func measure(_ width: Double?, _ height: Double?) -> Size {
        let own = super.measure(width, height)
        return Size(width: self.width ?? own.width, height: self.height ?? own.height)
    }
}

private final class LimitsBox: Around {
    let limits: [Double?]
    init(_ child: Sized, _ limits: [Double?], _ alignment: Alignment) {
        self.limits = limits
        super.init(child)
        self.alignment = alignment
    }
    override func inner(_ width: Double?, _ height: Double?) -> (Double?, Double?) {
        func proposal(_ size: Double?, _ first: Int, own: () -> Double) -> Double? {
            let (low, ideal, high) = (limits[first] ?? 0, limits[first + 1], limits[first + 2] ?? .infinity)
            if let size = size ?? ideal { return max(low, min(size, high)) }
            guard low > 0 || high < .infinity else { return nil }
            // As recorded, a child whose ideal length is outside the limits gets the nearest one inside.
            let own = own(), inside = max(low, min(own, high))
            return inside == own ? nil : inside
        }
        let width = proposal(width, 0) { child.size(width, height).width }
        return (width, proposal(height, 3) { child.size(width, height).height })
    }
    override func measure(_ width: Double?, _ height: Double?) -> Size {
        let own = super.measure(width, height)
        func result(_ size: Double?, _ child: Double, _ first: Int) -> Double {
            let (low, ideal, high) = (limits[first], limits[first + 1], limits[first + 2])
            guard let size else { return max(low ?? 0, min(ideal ?? child, high ?? .infinity)) }
            let least = low ?? child
            return max(least, min(size, max(high ?? child, least)))
        }
        return Size(width: result(width, own.width, 0), height: result(height, own.height, 3))
    }
}

private final class AspectBox: Around {
    let ratio: Double?, fits: Bool
    init(_ child: Sized, _ ratio: Double?, fits: Bool) {
        (self.ratio, self.fits) = (ratio, fits)
        super.init(child)
    }
    override func inner(_ width: Double?, _ height: Double?) -> (Double?, Double?) {
        let own = child.size(nil, nil)
        let ratio = self.ratio ?? (own.height == 0 ? 1 : own.width / own.height)
        guard let width else { return height.map { ($0 * ratio, $0) } ?? (own.width, self.ratio == nil ? own.height : own.width / ratio) }
        if let height, (width > height * ratio) == fits { return (height * ratio, height) }
        return (width, width / ratio)
    }
}

private final class FixedBox: Around {
    let width, height: Bool
    init(_ child: Sized, width: Bool, height: Bool) {
        (self.width, self.height) = (width, height)
        super.init(child)
    }
    override func inner(_ width: Double?, _ height: Double?) -> (Double?, Double?) { (self.width ? nil : width, self.height ? nil : height) }
}

/// A step that tells an object where the view is, or changes `spaces` for the views inside.
@MainActor class Placing: PlaceMark {
    func place(_ box: Box, in scene: Scenery) {}
    func box(_ child: Sized) -> Sized { MarkBox(child, self) }
}

/// The name of the space of every scroll view.
struct ScrollSpace: Hashable {
    /// The way that scrolls. Not part of the name.
    var axis = Axis.vertical
    static func == (a: Self, b: Self) -> Bool { true }
    func hash(into hasher: inout Hasher) {}
}

private final class MarkBox: Around {
    let mark: Placing
    init(_ child: Sized, _ mark: Placing) {
        self.mark = mark
        super.init(child)
    }
    override func place(_ x: Double, _ y: Double, _ width: Double?, _ height: Double?, in scene: Scenery) {
        guard scene.tells else { return child.put(x, y, width, height, in: scene) }
        let (own, count) = (size(width, height), scene.spaces.count)
        mark.place(Box(x: x, y: y, width: own.width, height: own.height), in: scene)
        child.put(x, y, width, height, in: scene)
        scene.spaces.removeLast(scene.spaces.count - count)
    }
}

/// The view that a popover points at.
private final class AnchorBox: Around {
    override func place(_ x: Double, _ y: Double, _ width: Double?, _ height: Double?, in scene: Scenery) {
        let own = size(width, height)
        scene.anchor = Box(x: x, y: y, width: own.width, height: own.height)
        child.put(x, y, width, height, in: scene)
    }
}

/// A view with others in front of it or behind it, which take its size. Lists among those build all their rows.
private final class BesideBox: Around {
    let other: Sized, isBehind: Bool
    init(_ child: Sized, _ other: Sized, _ alignment: Alignment, isBehind: Bool) {
        (self.other, self.isBehind) = (other, isBehind)
        super.init(child)
        self.alignment = alignment
    }
    override func place(_ x: Double, _ y: Double, _ width: Double?, _ height: Double?, in scene: Scenery) {
        let own = size(width, height)
        func placeOther() {
            let outer = (scene.scrolls, scene.holdings)
            center(other, in: Box(x: x, y: y, width: own.width, height: own.height), own.width, own.height, alignment, scene, by: OfferedBox(child, width, height))
            (scene.scrolls, scene.holdings) = outer
        }
        if isBehind { placeOther() }
        child.put(x, y, width, height, in: scene)
        if !isBehind { placeOther() }
    }
}

private final class EdgeBox: Around {
    let edges: Edge.Set
    init(_ child: Sized, _ edges: Edge.Set) {
        self.edges = edges
        super.init(child)
    }
    override func place(_ x: Double, _ y: Double, _ width: Double?, _ height: Double?, in scene: Scenery) {
        let own = size(width, height), box = Box(x: x, y: y, width: own.width, height: own.height), grown = scene.bleed(box)
        if edges.contains(.vertical), y < scene.safe.y - 0.5, y + own.height > scene.safe.y + scene.safe.height + 0.5 {
            return child.put(x, (scene.roof + Scenery.screen.height - own.height) / 2, width, height, in: scene)
        }
        let top = edges.contains(.top) ? grown.y : y
        let bottom = edges.contains(.bottom) ? grown.y + grown.height : y + own.height
        if top == y, bottom == y + own.height { return child.put(x, y, width, height, in: scene) }
        child.put(x, top, own.width, bottom - top, in: scene)
    }
}

/// `offset` and `position`. Other effects leave the view in its place.
private final class MovedBox: Around {
    let isOffset: Bool, x, y: Double
    init?(_ child: Sized, _ json: String) {
        let parts = json.dropFirst().dropLast().split(separator: ",")
        guard parts.count == 3, parts[0] == "\"offset\"" || parts[0] == "\"position\"", let x = Double(parts[1]), let y = Double(parts[2]) else { return nil }
        (isOffset, self.x, self.y) = (parts[0] == "\"offset\"", x, y)
        super.init(child)
    }
    override func measure(_ width: Double?, _ height: Double?) -> Size {
        let own = super.measure(width, height)
        return isOffset ? own : Size(width: width ?? own.width, height: height ?? own.height)
    }
    override func place(_ x: Double, _ y: Double, _ width: Double?, _ height: Double?, in scene: Scenery) {
        if isOffset { return child.put(x + self.x, y + self.y, width, height, in: scene) }
        let own = child.size(width, height)
        child.put(x + self.x - own.width / 2, y + self.y - own.height / 2, width, height, in: scene)
    }
}

/// A UIKit view.
private final class OwnBox: Around {
    let grows, shrinks: (width: Bool, height: Bool)
    init(_ child: Sized, grows: (width: Bool, height: Bool), shrinks: (width: Bool, height: Bool)) {
        (self.grows, self.shrinks) = (grows, shrinks)
        super.init(child)
        ends = (.box, .box)
    }
    override func inner(_ width: Double?, _ height: Double?) -> (Double?, Double?) {
        func fit(_ proposed: Double?, _ own: Double, _ grows: Bool, _ shrinks: Bool) -> Double {
            guard let proposed, proposed > own ? grows : shrinks else { return own }
            return proposed
        }
        let own = child.size(nil, nil)
        let width = fit(width, own.width, grows.width, shrinks.width)
        return (width, fit(height, width < own.width ? child.size(width, nil).height : own.height, grows.height, shrinks.height))
    }
    override func measure(_ width: Double?, _ height: Double?) -> Size {
        let (width, height) = inner(width, height)
        return Size(width: width!, height: height!)
    }
}

/// A row with its badge at the end.
private final class BadgedBox: Around {
    let badge: Size
    init(_ child: Sized, _ badge: Size) {
        self.badge = badge
        super.init(child)
        alignment = .leading
    }
    override func inner(_ width: Double?, _ height: Double?) -> (Double?, Double?) { (width.map { max(0, $0 - badge.width - 8) }, height) }
    override func measure(_ width: Double?, _ height: Double?) -> Size {
        let own = super.measure(width, height)
        return Size(width: max(own.width + badge.width + 8, width ?? 0), height: max(own.height, badge.height))
    }
}

private final class ButtonBox: Around {
    let isBordered, isCircle, isFull: Bool
    init(_ child: Sized, isBordered: Bool, isCircle: Bool, isFull: Bool) {
        (self.isBordered, self.isCircle, self.isFull) = (isBordered, isCircle, isFull)
        super.init(child)
        alignment = .center
        if isBordered { ends = (.box, .box) }
    }
    override func inner(_ width: Double?, _ height: Double?) -> (Double?, Double?) {
        isBordered ? (width.map { max(0, $0 - 24) }, height.map { max(0, $0 - 14) }) : (isFull ? width.map { max(0, $0 - 20) } : width, height)
    }
    override func measure(_ width: Double?, _ height: Double?) -> Size {
        let own = super.measure(width, height)
        if isBordered {
            let (width, height) = (own.width + 24, own.height + 14)
            return isCircle ? Size(width: max(width, height), height: max(width, height)) : Size(width: width, height: height)
        }
        return isFull ? Size(width: max(own.width + 20, width ?? 0), height: own.height) : own
    }
}

final class StackBox: Sized {
    let isRow: Bool, children: [Sized], gaps: [Double], alignment: Double
    /// Whether a row aligns the first or the last baselines of its texts instead of a side.
    let last: Bool?
    /// The line on which the children meet, if one of them may have it anywhere.
    private let line: Line?
    private let hasGuides: Bool
    private var plans: [[Double?]: [Double?]] = [:]

    init(isRow: Bool, _ children: [Sized], gap: Double?, alignment: Double, last: Bool? = nil, line: Line? = nil) {
        hasGuides = children.contains(where: \.isGuided)
        self.line = last.map { $0 ? .last : .first } ?? (hasGuides || line?.own != nil ? line : nil)
        (self.isRow, self.children, self.alignment, self.last) = (isRow, children, alignment, last)
        gaps = zip(children, children.dropFirst()).map { first, second in
            gap ?? (!isRow ? EdgeKind.gap(first.ends.1, second.ends.0) : first.ends.1.isEmpty || second.ends.0.isEmpty ? 0 : 8)
        }
        super.init()
        ends = isRow ? EdgeKind.together(children) : (children.first?.ends.0 ?? .box, children.last?.ends.1 ?? .box)
    }

    private func ask(_ child: Sized, _ along: Double?, _ across: Double?) -> (Double, Double) {
        let size = isRow ? child.size(along, across) : child.size(across, along)
        return isRow ? (size.width, size.height) : (size.height, size.width)
    }

    /// The least flexible views choose first, and each may take an equal share of what is left.
    private func proposals(_ along: Double?, _ across: Double?) -> [Double?] {
        guard let along, along != .infinity else { return children.map { _ in along } }
        if let plan = plans[[along, across]] { return plan }
        let least = children.map { ask($0, 0, across).0 }
        let spread = children.indices.map { ask(children[$0], .infinity, across).0 - least[$0] }
        var result = [Double?](repeating: 0, count: children.count)
        var (left, waiting) = (along - gaps.reduce(0, +), least.reduce(0, +))
        for priority in Set(children.map(\.priority)).sorted(by: >) {
            let group = children.indices.filter { children[$0].priority == priority }
            waiting -= group.reduce(0) { $0 + least[$1] }
            left -= waiting
            for (done, index) in group.sorted(by: { (spread[$0], $0) < (spread[$1], $1) }).enumerated() {
                let share = max(0, left / Double(group.count - done))
                result[index] = share
                left -= ask(children[index], share, across).0
            }
            left += waiting
        }
        plans[[along, across]] = result
        return result
    }

    override func measure(_ width: Double?, _ height: Double?) -> Size {
        let (along, across) = isRow ? (width, height) : (height, width)
        var (long, wide) = (gaps.reduce(0, +), 0.0)
        let shares = proposals(along, across), sizes = zip(children, shares).map { ask($0, $1, across) }
        for size in sizes { (long, wide) = (long + size.0, max(wide, size.1)) }
        if line != nil, !sizes.isEmpty {
            let bases = bases(shares, across, sizes)
            wide = bases.max()! + zip(sizes, bases).map { $0.1 - $1 }.max()!
        }
        return isRow ? Size(width: long, height: wide) : Size(width: wide, height: long)
    }

    /// Where the line is in each child.
    private func bases(_ shares: [Double?], _ across: Double?, _ sizes: [(Double, Double)]) -> [Double] {
        children.indices.map { isRow ? children[$0].line(line!, false, shares[$0], across) : children[$0].line(line!, true, across, shares[$0]) }
    }

    /// How far each child starts from the top of a row or the leading edge of a column.
    private func tops(_ shares: [Double?], _ across: Double?, _ sizes: [(Double, Double)], _ own: Size) -> [Double] {
        guard line != nil else { return sizes.map { ((isRow ? own.height : own.width) - $0.1) * alignment } }
        let bases = bases(shares, across, sizes)
        return bases.map { (bases.max() ?? 0) - $0 }
    }

    override var isGuided: Bool { hasGuides }
    override func guide(_ line: Line, _ isAcross: Bool, _ width: Double?, _ height: Double?) -> Double? {
        hasGuides ? line.together(zip(children, spots(width, height)).compactMap { child, spot in
            child.guide(line, isAcross, spot.width, spot.height).map { $0 + (isAcross ? spot.x : spot.y) }
        }) : nil
    }

    /// The highest first baseline, or the lowest last one.
    override func baseline(_ width: Double?, _ height: Double?, last: Bool) -> Double? {
        let (along, across) = isRow ? (width, height) : (height, width)
        let shares = proposals(along, across), sizes = zip(children, shares).map { ask($0, $1, across) }
        let tops = isRow ? tops(shares, across, sizes, size(width, height)) : []
        var (at, found) = (0.0, [Double]())
        for (index, child) in children.enumerated() {
            let base = isRow ? child.baseline(shares[index], across, last: last) : child.baseline(across, shares[index], last: last)
            if let base { found.append(base + (isRow ? tops[index] : at)) }
            at += sizes[index].0 + (index < gaps.count ? gaps[index] : 0)
        }
        return last ? found.max() : found.min()
    }

    /// Where each child starts, and what it is offered.
    func spots(_ width: Double?, _ height: Double?) -> [(x: Double, y: Double, width: Double?, height: Double?)] {
        let (along, across) = isRow ? (width, height) : (height, width)
        let shares = proposals(along, across), sizes = zip(children, shares).map { ask($0, $1, across) }
        let tops = tops(shares, across, sizes, size(width, height))
        var at = 0.0
        return children.indices.map { index in
            defer { at += sizes[index].0 + (index < gaps.count ? gaps[index] : 0) }
            return isRow ? (at, tops[index], shares[index], across) : (tops[index], at, across, shares[index])
        }
    }

    override func place(_ x: Double, _ y: Double, _ width: Double?, _ height: Double?, in scene: Scenery) {
        for (child, spot) in zip(children, spots(width, height)) { child.put(x + spot.x, y + spot.y, spot.width, spot.height, in: scene) }
    }
}

private final class LayersBox: Sized {
    let children: [Sized], alignment: Alignment
    /// Whether the views may meet elsewhere than at a part of their size.
    private let meets: Bool, hasGuides: Bool
    init(_ children: [Sized], _ alignment: Alignment) {
        (self.children, self.alignment) = (children, alignment)
        hasGuides = children.contains(where: \.isGuided)
        meets = hasGuides || alignment.horizontal.line.own != nil || alignment.vertical.line.own != nil
            || alignment.vertical == .firstTextBaseline || alignment.vertical == .lastTextBaseline
        super.init()
        ends = EdgeKind.together(children)
    }

    /// The size, and where each child starts.
    private func plan(_ width: Double?, _ height: Double?) -> (Size, [(Double, Double)]) {
        let sizes = children.map { $0.size(width, height) }
        guard meets else {
            let own = Size(width: sizes.map(\.width).max() ?? 0, height: sizes.map(\.height).max() ?? 0), part = alignment.part
            return (own, sizes.map { ((own.width - $0.width) * part.0, (own.height - $0.height) * part.1) })
        }
        let lines = children.map { ($0.line(alignment.horizontal.line, true, width, height), $0.line(alignment.vertical.line, false, width, height)) }
        let (left, top) = (lines.map(\.0).max() ?? 0, lines.map(\.1).max() ?? 0)
        return (Size(width: left + (zip(sizes, lines).map { $0.width - $1.0 }.max() ?? 0), height: top + (zip(sizes, lines).map { $0.height - $1.1 }.max() ?? 0)),
                lines.map { (left - $0.0, top - $0.1) })
    }
    override func measure(_ width: Double?, _ height: Double?) -> Size { plan(width, height).0 }
    override func place(_ x: Double, _ y: Double, _ width: Double?, _ height: Double?, in scene: Scenery) {
        for (child, start) in zip(children, plan(width, height).1) { child.put(x + start.0, y + start.1, width, height, in: scene) }
    }
    override var isGuided: Bool { hasGuides }
    override func guide(_ line: Line, _ isAcross: Bool, _ width: Double?, _ height: Double?) -> Double? {
        hasGuides ? line.together(zip(children, plan(width, height).1).compactMap { child, start in
            child.guide(line, isAcross, width, height).map { $0 + (isAcross ? start.0 : start.1) }
        }) : nil
    }
    override func baseline(_ width: Double?, _ height: Double?, last: Bool) -> Double? {
        let found = zip(children, plan(width, height).1).compactMap { child, start in child.baseline(width, height, last: last).map { $0 + start.1 } }
        return last ? found.max() : found.min()
    }
}

/// A navigation or tool bar, and the rest of the screen centered below it.
private final class ScreenBox: Sized {
    let bar: Double, drop: Double?, content: Sized
    /// `drop` is how far the items of a navigation bar start below its top. With other views above the bar it is at least 10.
    init(bar: Double, drop: Double? = nil, isBelowTitle: Bool, _ content: Sized) {
        (self.bar, self.drop, self.content) = (bar, drop, content)
        var top = content
        while let inside = (top as? StackBox)?.children ?? (top as? LayersBox)?.children, inside.count == 1 { top = inside[0] }
        if isBelowTitle { (top as? ScrollBox)?.isBelowTitle = true }
    }
    override func place(_ x: Double, _ y: Double, _ width: Double?, _ height: Double?, in scene: Scenery) {
        let own = size(width, height)
        let outer = scene.room
        let bar = if let drop, abs(y - outer.y) >= 0.5 { bar + max(0, 10 - drop) } else { bar }
        let room = Box(x: x, y: y + bar, width: own.width, height: max(0, own.height - bar))
        if abs(y - outer.y) < 0.5 { scene.room = room }
        center(content, in: room, room.width, room.height, .center, scene)
        scene.room = outer
    }
}

/// The view beside a bar of `safeAreaInset`. If the bar touches the safe area, the view reaches the edge of the screen behind it.
private final class InsetBox: Around {
    let bar: Sized, gap: Double, isTop: Bool
    init(_ child: Sized, _ bar: Sized, _ gap: Double, isTop: Bool) {
        (self.bar, self.gap, self.isTop) = (bar, gap, isTop)
        super.init(child)
    }
    override func place(_ x: Double, _ y: Double, _ width: Double?, _ height: Double?, in scene: Scenery) {
        let outer = (scene.safe, scene.room), taken = bar.size(width, nil).height + gap, end = y + size(width, height).height
        func cut(_ area: inout Box) {
            if isTop, abs(y - taken - area.y) < 0.5 { (area.y, area.height) = (y, area.y + area.height - y) }
            if !isTop, abs(end + taken - area.y - area.height) < 1 { area.height -= taken }
        }
        cut(&scene.safe)
        cut(&scene.room)
        let before = scene.under, view = Box(x: x, y: y, width: 0, height: end - y)
        // One bar can stand inside another.
        let all = before.map { $0.view.y == y - (isTop ? taken : 0) || $0.view.y + $0.view.height == end + (isTop ? 0 : taken) ? $0.all : view } ?? view
        let top = isTop ? min(all.y, y - taken) : all.y, bottom = isTop ? all.y + all.height : max(all.y + all.height, end + taken)
        scene.under = (view, Box(x: x, y: top, width: 0, height: bottom - top))
        child.put(x, y, width, height, in: scene)
        (scene.safe, scene.room, scene.under) = (outer.0, outer.1, before)
    }
}

/// Tabs, a tool bar or a search field at the bottom of the screen, over what is left for the content.
private final class DockBox: Sized {
    let content: Sized, isTabs, isFree, isSearch, hasAccessory: Bool
    init(_ content: Sized, isTabs: Bool, isFree: Bool, isSearch: Bool, hasAccessory: Bool) {
        (self.content, self.isTabs, self.isFree, self.isSearch, self.hasAccessory) = (content, isTabs, isFree, isSearch, hasAccessory)
    }
    override func place(_ x: Double, _ y: Double, _ width: Double?, _ height: Double?, in scene: Scenery) {
        let own = size(width, height), isAboveAnother = scene.safe.y + scene.safe.height < 839.5
        let room = scene.keyboard != nil && !isSearch ? 0 : !isSearch && (isFree || !isTabs && isAboveAnother) ? 48.0 : isTabs ? hasAccessory ? 105 : 49 : 52
        scene.safe.height -= room
        center(content, in: Box(x: x, y: y, width: own.width, height: own.height - room), own.width, own.height - room, .center, scene)
        scene.safe.height += room
    }
}

/// A list or scroll view. Its content keeps its ideal length along the scrolling axes.
@MainActor class ScrollBox: Sized {
    let spot: ScrollSpot
    /// Whether it follows a large title or a search field, which no space parts from the first card.
    var isBelowTitle = false
    private(set) var box = Box(x: 0, y: 0, width: 0, height: 0)
    private(set) var isPlacing = false
    /// How far it shows its content under bars above and below it.
    private(set) var bars = (top: 0.0, bottom: 0.0)

    init(_ spot: ScrollSpot) { self.spot = spot }

    var axes: Axis.Set { .vertical }
    /// The app's own margins above, before, below and after the content, which keep a view that is scrolled to off the edges.
    var margins: [Double] { [0, 0, 0, 0] }
    /// The size of all its content.
    func content() -> Size { Size(width: 0, height: 0) }
    func placeContent(_ x: Double, _ y: Double, in scene: Scenery) {}

    override final func place(_ x: Double, _ y: Double, _ width: Double?, _ height: Double?, in scene: Scenery) {
        let own = size(width, height)
        box = Box(x: x, y: y, width: own.width, height: own.height)
        scene.scrolls.append(self)
        let shown = scene.bleed(box)
        bars = (max(0, box.y - shown.y), max(0, shown.y + shown.height - box.y - box.height))
        if let under = scene.under {
            if abs(under.view.y - box.y) < 0.5 { bars.top = max(bars.top, box.y - under.all.y) }
            if abs(under.view.y + under.view.height - box.y - box.height) < 0.5 {
                bars.bottom = max(bars.bottom, under.all.y + under.all.height - box.y - box.height)
            }
        }
        let outer = (scene.clip, scene.length, scene.container), edges = margins
        scene.clip = scene.clip.intersection(scene.bleed(box))
        scene.length = (own.width, own.height)
        scene.container = (max(0, own.width - edges[1] - edges[3]), max(0, own.height - edges[0] - edges[2]))
        isPlacing = true
        scene.spaces.append((AnyHashable(ScrollSpace(axis: isVertical ? .vertical : .horizontal)), box))
        defer { scene.spaces.removeLast() }
        placeContent(x - spot.x, y - spot.y, in: scene)
        isPlacing = false
        (scene.clip, scene.length, scene.container) = outer
    }

    var isVertical: Bool { axes.contains(.vertical) }
    var area: Double { box.width * box.height }
    var place: Double { isVertical ? spot.y : spot.x }
    /// Nearly its own length, so that a row at the edge shows whole on the next page.
    var page: Double { max(1, (isVertical ? box.height : box.width) * 0.9) }

    func scroll(by points: Double) {
        if isVertical { spot.y += points } else { spot.x += points }
        _ = clampSpot(byHand: true)
    }

    /// Follows its content, whose start changed its length.
    func shift(by points: Double) { if isVertical { spot.y += points } else { spot.x += points } }

    /// Keeps to the content. Returns whether the place changed.
    func clampSpot(byHand: Bool = false) -> Bool {
        let (before, size) = ((spot.x, spot.y), content())
        if let pull = spot.pull {
            pull.place(spot, spare: (size.width - box.width, size.height - box.height), axes: axes, byHand: byHand, aligns: self is ScrollViewBox)
            return before != (spot.x, spot.y)
        }
        spot.x = axes.contains(.horizontal) ? max(0, min(spot.x, size.width - box.width)) : 0
        spot.y = axes.contains(.vertical) ? max(0, min(spot.y, size.height - box.height)) : 0
        return before != (spot.x, spot.y)
    }

    /// Scrolls so that the anchor of a view meets that of this one, or as little as shows all of the view.
    func reveal(_ target: Box, _ anchor: UnitPoint?) {
        func move(_ place: inout Double, _ start: Double, _ length: Double, _ room: Double, _ part: Double?) {
            if let part { place += start + part * length - part * room } else if start < 0 || length > room { place += start }
            else if start + length > room { place += start + length - room }
        }
        let edges = margins
        if axes.contains(.horizontal) { move(&spot.x, target.x - box.x - edges[1], target.width, box.width - edges[1] - edges[3], anchor?.x) }
        if axes.contains(.vertical) { move(&spot.y, target.y - box.y - edges[0], target.height, box.height - edges[0] - edges[2], anchor?.y) }
        _ = clampSpot(byHand: true)
    }
}

final class ScrollViewBox: ScrollBox {
    let child: Sized
    private let node: Node
    override var margins: [Double] { edges }
    private let edges: [Double]
    init(_ node: Node, _ child: Sized) {
        (self.node, self.child, edges) = (node, child, node.margins.map { $0 ?? 0 })
        super.init(node.spot ?? ScrollSpot())
    }
    override var axes: Axis.Set { node.scrollAxes ?? .vertical }
    private func inner(_ width: Double?, _ height: Double?) -> (Double?, Double?) {
        (axes.contains(.horizontal) ? nil : width.map { max(0, $0 - edges[1] - edges[3]) }, axes.contains(.vertical) ? nil : height.map { max(0, $0 - edges[0] - edges[2]) })
    }
    override func measure(_ width: Double?, _ height: Double?) -> Size {
        let (w, h) = inner(width, height)
        let own = padded(child.size(w, h))
        return Size(width: axes.contains(.horizontal) ? width ?? own.width : own.width,
                    height: axes.contains(.vertical) ? height ?? own.height : own.height)
    }
    override func content() -> Size {
        let (w, h) = inner(box.width, box.height)
        return padded(child.size(w, h))
    }
    private func padded(_ size: Size) -> Size { Size(width: size.width + edges[1] + edges[3], height: size.height + edges[0] + edges[2]) }
    override func placeContent(_ x: Double, _ y: Double, in scene: Scenery) {
        let (w, h) = inner(box.width, box.height)
        child.put(x + edges[1], y + edges[0], w, h, in: scene)
    }
}

extension Line {
    /// Where a container has the line, by the guides in it. The middle of several is a guess.
    fileprivate func together(_ places: [Double]) -> Double? {
        if places.isEmpty { return nil }
        if self == .first { return places.min() }
        return self == .last ? places.max() : places.reduce(0, +) / Double(places.count)
    }
}

extension Alignment {
    /// The part of the spare room before the view.
    var part: (Double, Double) {
        (horizontal == .leading ? 0 : horizontal == .center ? 0.5 : 1, vertical == .top ? 0 : vertical == .center ? 0.5 : 1)
    }
}

/// Turns nodes into views that know their size.
@MainActor final class Measurer {
    private var rulers: [String: Ruler] = [:]
    private let isInSheet: Bool
    /// Whether a field here has the keyboard, and whether that has a bar above it.
    private(set) var isTyping = false, hasKeyboardBar = false

    init(isInSheet: Bool) { self.isInSheet = isInSheet }

    func ruler(_ face: Typeface) -> Ruler {
        let key = "\(face.size) \(face.weight) \(face.design.rawValue)"
        if let ruler = rulers[key] { return ruler }
        let ruler = Ruler(face)
        rulers[key] = ruler
        return ruler
    }

    /// Outside of a list, a section is only the views in it.
    func views(_ nodes: [Node], _ face: Typeface, isRow: Bool? = nil) -> [Sized] {
        nodes.flatMap { $0.isSection ? views($0.children ?? [], face, isRow: isRow) : [view($0, face, isRow: isRow)] }
    }

    func view(_ node: Node, _ outer: Typeface, isRow: Bool? = nil) -> Sized {
        var view = unnamed(node, outer, isRow: isRow)
        if node.isAnchor { view = AnchorBox(view) }
        view.cell = node.cell
        return view
    }

    private func unnamed(_ node: Node, _ outer: Typeface, isRow: Bool?) -> Sized {
        var face = outer
        face.take(node)
        var badge: Size?
        if let text = node.badge?.text, face.isInRow {
            badge = TextBox([(text, face, nil)], face, limit: 1, in: self).size(nil, nil)
            if !node.isNavigationLink {
                var node = node
                node.badge = nil
                return BadgedBox(unnamed(node, outer, isRow: isRow), badge!)
            }
        }
        guard ["button", "toggle", "field"].contains(node.kind) else { return steps(plain(node, face, isRow: isRow), node.steps[...], face) }
        let count = min(node.labelSteps ?? 0, node.steps.count)
        var label = steps(label(node, face), node.steps[..<count], face)
        if let badge { label = BadgedBox(label, badge) }
        let isBordered = !node.isGesture && node.picker == nil && (face.style == .bordered || face.style == .borderedProminent)
        let control: Sized = switch node.kind {
        case "toggle": ToggleBox(label, isUnlabeled: node.hidesLabel, isInRow: face.isInRow)
        case "field": field(label, node)
        default: ButtonBox(label, isBordered: isBordered, isCircle: face.name("buttonShape") == "circle", isFull: (node.isNavigationLink || node.picker == "row") && face.isInRow && !isBordered)
        }
        return steps(control, node.steps[count...], face)
    }

    private func field(_ label: Sized, _ node: Node) -> Sized {
        if node.text.contains(where: { $0.key == "keyboard" }) { isTyping = true }
        return FieldBox(label, node.textFieldStyle == nil ? 0 : 7, node.fieldForm, isEmpty: node.value?.isEmpty != false)
    }

    private func image(_ node: Node, _ face: Typeface) -> Sized {
        let isFile = node.symbol?.file != nil
        if let (width, height) = node.stretch {
            return ImageBox(isFile ? Size(width: width, height: height) : SymbolSizes.size(node.title ?? "", face, isResizable: true), stretches: true)
        }
        let own = icon(node, node.title, face)
        return ImageBox(own, stretches: false, base: isFile ? own.height : own.height / 2 + 0.352 * face.size, edge: isFile ? .box : .symbol)
    }

    private func icon(_ node: Node, _ name: String?, _ face: Typeface) -> Size {
        node.symbol.map { Size(width: $0.width, height: $0.height) } ?? SymbolSizes.size(name ?? "", face)
    }

    /// The texts that `+` joined, or the only one.
    private func runs(_ title: String?, _ parts: [[Node]]?, _ face: Typeface) -> [TextBox.Run] {
        let joined = parts?.first?.filter { $0.title?.isEmpty == false }.map { run in
            var inner = face
            inner.take(run)
            return (run.title!, inner, run.isSymbol ? TextBox.Icon(icon(run, run.title, inner), isFile: run.symbol?.file != nil, inner.size) : nil)
        }
        return joined?.isEmpty == false ? joined! : [(title ?? "", face, nil)]
    }

    /// The label of a bar is above it and its value below. A spinner has both below it.
    private func progress(_ node: Node, _ face: Typeface) -> Sized {
        guard let parts = node.parts, parts.count == 2 else { return BarBox() }
        var small = face
        small.font = .caption
        let isBar = node.text.contains { $0.key == "fraction" }
        if face.name("progressStyle") ?? (isBar ? "linear" : "circular") == "linear" {
            return StackBox(isRow: false, views(parts[0], face, isRow: false) + [BarBox()] + views(parts[1], small, isRow: false), gap: 4, alignment: 0)
        }
        let side = ["large", "extraLarge"].contains(face.name("controlSize")) ? 37.0 : 20
        let spinner = ImageBox(Size(width: side, height: side), stretches: false)
        return StackBox(isRow: false, [spinner] + views(parts[0], face, isRow: false) + views(parts[1], small, isRow: false), gap: 6.39, alignment: 0.5)
    }

    /// The sizes of gauges.py.
    private func gauge(_ style: String, _ parts: [[Node]], _ face: Typeface) -> Sized {
        if style.hasPrefix("accessoryCircular") { return ImageBox(Size(width: 58, height: 58), stretches: false) }
        func labels(_ index: Int, isRow: Bool, _ face: Typeface) -> [Sized] { views(parts[index], face, isRow: isRow) }
        let name = labels(0, isRow: false, face), current = labels(1, isRow: false, face)
        if style == "own" { return name.count == 1 ? name[0] : StackBox(isRow: false, name, gap: nil, alignment: 0.5) }
        let least = labels(2, isRow: true, face), most = labels(3, isRow: true, face)
        switch style {
        case "accessoryLinear":
            let row = StackBox(isRow: true, (least.isEmpty ? labels(1, isRow: true, face) : least) + [BarBox(8)] + most, gap: 8, alignment: 0.5)
            return FrameBox(row, nil, 8, .center)
        case "accessoryLinearCapacity":
            var small = face
            small.font = .caption
            let inner = StackBox(isRow: false, name + [BarBox()] + labels(1, isRow: false, small), gap: 4, alignment: 0)
            return StackBox(isRow: true, least + [inner] + most, gap: 8, alignment: 0.5)
        default:
            let row = LimitsBox(StackBox(isRow: true, least + [BarBox(6)] + most, gap: 8, alignment: 0.5), [nil, nil, nil, 16, nil, nil], .center)
            let top = name.isEmpty ? row : StackBox(isRow: false, name + [row], gap: 10.57, alignment: 0.5)
            return current.isEmpty ? top : StackBox(isRow: false, [top] + current, gap: 6.51, alignment: 0.5)
        }
    }

    private func label(_ node: Node, _ face: Typeface) -> Sized {
        if let content = node.content, node.picker == nil {
            let view = joined(views(content, face, isRow: true))
            return node.isDisclosure && !face.isInRow ? PaddingBox(view, [4, 0, 4, 0]) : view
        }
        if node.picker == "menu" || node.picker == "link" {
            let title = !face.isInRow || node.hidesLabel ? nil : node.content.map { joined(views($0, face, isRow: true)) }
                ?? TextBox([(node.title ?? "", face, nil)], face, limit: 1, in: self)
            let text = TextBox([(node.value ?? "", face, nil)], face, limit: 1, in: self)
            let icon = node.parts?.first?.first
            return ChoiceBox(title, text, icon: icon.map { image($0, face) }, isIconOnly: icon != nil && icon?.title == node.value, isMenu: node.picker == "menu")
        }
        if node.isSymbol { return image(node, face) }
        let isField = node.kind == "field"
        let title = isField ? node.value.flatMap { $0.isEmpty ? nil : $0 } ?? node.title : node.title
        let isLong = node.fieldForm == .tall || node.fieldForm == .editor
        let shown = node.fieldForm == .secure && node.value?.isEmpty == false ? String(repeating: "•", count: title!.unicodeScalars.count) : title
        let text = TextBox(runs(shown, isField ? nil : node.parts, face), face, limit: isField && !isLong ? 1 : nil, in: self)
        return node.kind == "button" && node.value != nil ? PairBox(text, icon(node, node.value, face)) : text
    }

    private func joined(_ views: [Sized]) -> Sized {
        views.count == 1 ? views[0] : StackBox(isRow: true, views, gap: nil, alignment: 0.5)
    }

    private func plain(_ node: Node, _ face: Typeface, isRow: Bool?) -> Sized {
        switch node.kind {
        case "text":
            if let content = node.content { return joined(views(content, face, isRow: isRow)) }
            return node.isSymbol ? image(node, face) : TextBox(runs(node.title, node.parts, face), face, limit: nil, in: self)
        case "progress":
            if let style = node.text.first(where: { $0.key == "gauge" }), let parts = node.parts {
                return gauge(String(style.value.dropFirst().dropLast()), parts, face)
            }
            return progress(node, face)
        case "slider":
            let track = SliderBox()
            guard let parts = node.parts, parts.count == 2 else { return track }
            let children = views(parts[0], face, isRow: true) + [track] + views(parts[1], face, isRow: true)
            return StackBox(isRow: true, children, gap: 8, alignment: 0.5)
        case "fill": return node.shape?.kind == .circle ? CircleBox() : Sized()
        case "spacer": return SpacerBox(isRow, node.gap ?? 8)
        case "divider": return DividerBox(isRow ?? false)
        default: break
        }
        let children = node.children ?? []
        if node.picker == "wheel" { return OptionsBox(ideal: 320, height: 216) }
        if node.picker == "segmented" {
            var small = Typeface()
            small.font = .system(size: 13, weight: .medium)
            let widest = children.map { option in
                var option = option
                option.kind = "text"
                return view(option, small).size(nil, nil).width
            }.max() ?? 0
            return OptionsBox(ideal: Double(children.count) * (widest + 20), height: 31)
        }
        if node.turnPage != nil { return PageBox(stack(children.filter { $0.kind != "dots" }, face)) }
        if let rows = node.list as? RowMeasuring { return rows.box(node, face, in: self) }
        if node.kind == "layers" { return LayersBox(views(children, face), node.layerAlignment ?? .center) }
        if node.kind == "scroll" { return ScrollViewBox(node, stack(children, face)) }
        if node.kind == "skip" { return Sized() }
        if node.isTabs || node.isDocked {
            if children.last?.children?.contains(where: { $0.slot == ToolbarItemPlacement.Slot.keyboard.rawValue }) == true { hasKeyboardBar = true }
            let isSearch = children.last?.children?.contains { $0.slot == ToolbarItemPlacement.Slot.lowSearch.rawValue } == true
            return DockBox(stack(Array(children.dropLast()), face), isTabs: node.isTabs, isFree: node.isFree, isSearch: isSearch, hasAccessory: children.last?.children?.last?.slot == "accessory")
        }
        if node.navigationBar != nil, let bar = children.first?.children {
            let titled = bar.contains { $0.kind == "text" }
            let searches = bar.filter { $0.slot == ToolbarItemPlacement.Slot.search.rawValue }
            let isSearching = searches.contains { $0.children?.count == 2 }
            let isAway = searches.contains { $0.children?.first?.text.contains { $0.key == "isAway" } == true }
            let isShown = titled || bar.contains { $0.kind == "button" || $0.slot != nil }
            let hasLargeTitle = titled && node.navigationBar != .inline && !isSearching
            let rows = (hasLargeTitle ? 52 : 0) + (isSearching ? 0 : Double(searches.count) * 54) - (isAway ? 54 : 0)
            let hasScopes = bar.contains { $0.slot == "scopes" }, isScopesOnly = hasScopes && bar.count == 1
            let height = isShown ? (isScopesOnly ? 0 : 54) + (hasScopes ? 36 : 0) + (isInSheet ? 16 : 0) + rows : 0.0
            return ScreenBox(bar: height, drop: isShown ? isInSheet ? 16 : 0 : nil, isBelowTitle: rows > 0, stack(Array(children.dropFirst()), face))
        }
        let isRow = node.kind == "row"
        let alignment = isRow ? Alignment(horizontal: .center, vertical: node.rowAlignment ?? .center).part.1
            : Alignment(horizontal: node.alignment ?? .center, vertical: .center).part.0
        var inside = views(children, face, isRow: isRow)
        if let edge = node.text.first(where: { $0.key == "barEdge" })?.value, !isRow, inside.count == 2 {
            let isTop = edge == "\"top\"", content = isTop ? 1 : 0
            inside[content] = InsetBox(inside[content], inside[1 - content], node.gap ?? 0, isTop: isTop)
        }
        return StackBox(isRow: isRow, inside, gap: node.isSpaced ? node.gap : nil, alignment: alignment,
                        last: !isRow ? nil : node.rowAlignment == .firstTextBaseline ? false : node.rowAlignment == .lastTextBaseline ? true : nil,
                        line: isRow ? (node.rowAlignment ?? .center).line : (node.alignment ?? .center).line)
    }

    func stack(_ nodes: [Node], _ face: Typeface) -> Sized {
        let children = views(nodes, face, isRow: false)
        return children.count == 1 ? children[0] : StackBox(isRow: false, children, gap: nil, alignment: 0.5)
    }

    private func steps(_ view: Sized, _ steps: ArraySlice<LayoutStep>, _ face: Typeface) -> Sized {
        steps.reduce(view) { view, step in
            switch step {
            case .padding(let edges): return PaddingBox(view, edges)
            case .frame(let width, let height, let alignment): return FrameBox(view, width, height, alignment)
            case .limits(let sizes, let alignment): return LimitsBox(view, sizes, alignment)
            case .aspect(let ratio, let mode): return AspectBox(view, ratio, fits: mode == .fit)
            case .own(let grows, let shrinks, _): return OwnBox(view, grows: grows, shrinks: shrinks)
            case .fixed(let width, let height): return FixedBox(view, width: width, height: height)
            case .priority(let value):
                let view = Around(view)
                view.priority = value
                return view
            case .place(let mark): return (mark as? Placing)?.box(view) ?? view
            case .behind(let nodes, let alignment): return BesideBox(view, LayersBox(views(nodes, face), alignment), alignment, isBehind: true)
            case .front(let nodes, let alignment), .mask(let nodes, let alignment):
                return BesideBox(view, LayersBox(views(nodes, face), alignment), alignment, isBehind: false)
            case .safeArea(let edges): return EdgeBox(view, edges)
            case .effect(let json): return MovedBox(view, json) ?? view
            case .fill, .border, .corners: return view
            }
        }
    }
}
