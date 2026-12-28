import Synchronization
import WebFoundation

extension Path {
    public var _vphoneClosedParts: Path {
        var result = Path()
        var part = Path()
        var start: CGPoint?
        for element in elements {
            switch element {
            case .move(let point):
                if part.currentPoint == start { result.addPath(part) }
                part = Path()
                start = point
                part.move(to: point)
            case .line(let point): part.addLine(to: point)
            case .quadCurve(let point, let control): part.addQuadCurve(to: point, control: control)
            case .curve(let point, let a, let b): part.addCurve(to: point, control1: a, control2: b)
            case .closeSubpath: part.closeSubpath()
            }
        }
        if part.currentPoint == start { result.addPath(part) }
        return result
    }
}

extension DisplayList {
    public mutating func _vphoneExclude(_ path: Path, style: StrokeStyle, in bounds: CGRect) {
        for line in path._flattened() {
            var mark = Path()
            mark.addLines(line.points)
            if line.closed { mark.closeSubpath() }
            var mask = Path(bounds.insetBy(dx: -style.lineWidth, dy: -style.lineWidth))
            mask.addPath(mark.strokedPath(style))
            append(.clipPath(mask, eoFill: true))
        }
    }
}

public struct OpenSymbol: Sendable {
    private struct Part: Sendable {
        enum Paint: String { case line, solid, both }
        let layer: Int, faint: Bool, erase: Substring
        let paths: [(paint: Paint, path: Path)]

        init(_ text: Substring) {
            let pieces = text.split(separator: ";"), head = pieces[0].split(separator: " ")
            layer = Int(head[0])!
            faint = head[1] == "1"
            erase = head[2]
            paths = pieces.dropFirst().map { piece in
                let fields = piece.split(separator: " ", maxSplits: 1)
                return (Paint(rawValue: String(fields[0]))!, Path(String(fields[1]))!)
            }
        }
    }

    private let name: String, box: CGRect, parts: [Part]
    public let colors: [String?]

    private static let missing = Mutex((icon: Set<String>(), ios: Set<String>()))
    public static var withoutIcon: [String] { missing.withLock { $0.icon.sorted() } }
    public static var missingOnIOS: [String] { missing.withLock { $0.ios.sorted() } }

    private static let table: [Substring: (frame: CGSize, drawing: Substring)] = {
        var table: [Substring: (frame: CGSize, drawing: Substring)] = [:]
        for line in blob.split(separator: "\n") {
            let fields = line.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
            let sides = numbers(fields[1])
            table[fields[0]] = (CGSize(width: sides[0], height: sides[1]), fields[2])
        }
        return table
    }()

    private static func numbers(_ text: Substring) -> [Double] { text.split(separator: " ").map { Double($0)! } }

    public static func isKnown(_ name: String) -> Bool {
        guard !name.isEmpty else { return false }
        guard let frame = table[name[...]]?.frame else {
            missing.withLock { _ = $0.icon.insert(name) }
            return false
        }
        if frame.width == 0 { missing.withLock { _ = $0.ios.insert(name) } }
        return frame.width > 0
    }

    public static func frame(_ name: String, pointSize: CGFloat, weight: Int, scale: CGFloat) -> (width: CGFloat, height: CGFloat, descent: CGFloat)? {
        guard let sides = table[name[...]]?.frame, sides.width > 0 else { return nil }
        let em = pointSize * scale
        func side(_ thirds: CGFloat) -> CGFloat { (max(thirds / 51 + (growth[weight] ?? 0), 0.05) * em * 3).rounded() / 3 }
        let height = side(sides.height)
        return (side(sides.width), height, height / 2 - drop * pointSize)
    }

    private func glyph(frame: CGSize) -> (SymbolGlyph, SymbolGlyphOutline) {
        let em = SymbolInk.pointSize, width = frame.width / 51 * em, height = frame.height / 51 * em
        let x = min(Self.room.0 * em / 2, width / 2 - 1), y = min(Self.room.1 * em / 2, height / 2 - 1)
        let ink = SymbolInk(width: width, height: height, left: x, top: y, right: width - x, bottom: height - y)
        var glyph = SymbolGlyph(icon: name, mode: 0, ink: ink)
        glyph.fallback = self
        return (glyph, SymbolGlyphOutline(firstElement: 0, bounds: (0, 0, 24, 24), ops: []))
    }

    @MainActor private static var parsed: [String: OpenSymbol] = [:]

    @MainActor static func glyph(named name: String) -> (SymbolGlyph, SymbolGlyphOutline)? {
        guard let (frame, drawing) = table[name[...]], frame.width > 0, !drawing.isEmpty else { return nil }
        if let symbol = parsed[name] { return symbol.glyph(frame: frame) }
        let fields = drawing.split(separator: "|", omittingEmptySubsequences: false)
        let box = numbers(fields[0])
        let symbol = OpenSymbol(name: name, box: CGRect(x: box[0], y: box[1], width: box[2] - box[0], height: box[3] - box[1]),
                                parts: fields[2].split(separator: "/").map(Part.init),
                                colors: fields[1].split(separator: " ").map { $0 == "-" ? nil : String($0) })
        parsed[name] = symbol
        return symbol.glyph(frame: frame)
    }

    public static func plate(_ name: String) -> (SymbolGlyph, SymbolGlyphOutline)? {
        guard !name.isEmpty else { return nil }
        let frame = table[name[...]]?.frame ?? usual
        guard frame.width > 0 else {
            missing.withLock { _ = $0.ios.insert(name) }
            return nil
        }
        return OpenSymbol(name: name, box: .zero, parts: [], colors: []).glyph(frame: frame)
    }

    public static func faded(_ color: RGBA) -> [RGBA] { fades.map { color.multiplyingAlpha(by: $0) } }

    public func paint(ink measured: SymbolInk, in bounds: CGRect, weight: Int, colors: [RGBA], fading: Bool = false, gradient: DisplayGradient? = nil,
                      into list: inout DisplayList) {
        guard bounds.width > 0, bounds.height > 0, !colors.isEmpty else { return }
        let across = bounds.width / measured.width, down = bounds.height / measured.height
        let ink = CGRect(x: bounds.minX + measured.left * across, y: bounds.minY + measured.top * down,
                         width: (measured.right - measured.left) * across, height: (measured.bottom - measured.top) * down)
        guard !parts.isEmpty else { return plate(in: ink, into: &list) }
        let edge = (Self.lines[weight] ?? Self.lines[400]!) * SymbolInk.pointSize
        let outer = parts.allSatisfy { $0.paths.allSatisfy { $0.paint == .solid } } ? 0 : edge
        func fit(_ room: CGFloat, _ side: CGFloat) -> CGFloat { side > 1 ? max(room - outer, 1) / side : .infinity }
        let fitScale = min(fit(measured.right - measured.left, box.width), fit(measured.bottom - measured.top, box.height))
        let scale = fitScale.isFinite ? fitScale : SymbolInk.pointSize / 256
        let place = CGAffineTransform(a: scale * across, b: 0, c: 0, d: scale * down,
                                      tx: ink.midX - box.midX * scale * across, ty: ink.midY - box.midY * scale * down)
        let grouped = parts.contains { $0.erase != "-" }
        if grouped { list.append(.beginGroup(opacity: 1)) }
        for part in parts {
            let paths = part.paths.map { ($0.paint, $0.path.applying(place)) }
            func stroke(_ extra: CGFloat = 0) -> StrokeStyle {
                StrokeStyle(lineWidth: (edge + scale * extra) * (across * down).squareRoot(), lineCap: .round, lineJoin: .round)
            }
            if part.erase == "around" || part.erase == "hole" && colors.count == 1 {
                let around = part.erase == "around"
                list.append(.beginBlend(.destinationOut, bounds: bounds))
                for (paint, path) in paths {
                    if paint != .line { list.append(.fillPath(path, .black)) }
                    if paint != .solid || around { list.append(.strokePath(path, style: stroke(around ? 2 * Self.gap : 0), .black)) }
                }
                list.append(.endGroup)
                if !around { continue }
            }
            var color = colors[min(part.layer + (fading && part.faint ? 1 : 0), colors.count) - 1]
            let opacity = color.alpha
            if opacity < 1 {
                list.append(.beginGroup(opacity: opacity))
                color.alpha = 1
            }
            for (paint, path) in paths {
                if paint != .line { list.append(gradient.map { .fillGradient(path, $0) } ?? .fillPath(path, color)) }
                if paint != .solid { list.append(gradient.map { .strokeGradient(path, style: stroke(), $0) } ?? .strokePath(path, style: stroke(), color)) }
            }
            if opacity < 1 { list.append(.endGroup) }
        }
        if grouped { list.append(.endGroup) }
    }

    private func plate(in box: CGRect, into list: inout DisplayList) {
        Self.missing.withLock { _ = $0.icon.insert(name) }
        list.append(.fillRRect(box, cornerRadius: min(box.width, box.height) / 5, RGBA(r: 237, g: 241, b: 239)))
        let words = name.split(separator: "."), rows = words.enumerated().map { $0.offset < words.count - 1 ? "\($0.element)." : "\($0.element)" }
        guard let longest = rows.map(\.count).max() else { return }
        let size = 0.9 * min(box.width / CGFloat(longest) / 0.61, box.height / CGFloat(rows.count))
        let font = DisplayFont(ResolvedFont(family: "system-monospaced", size: size, weight: .regular, italic: false, textStyle: nil))
        for (row, text) in rows.enumerated() {
            let origin = CGPoint(x: box.midX - CGFloat(text.count) * 0.305 * size, y: box.midY + (CGFloat(row) - CGFloat(rows.count - 1) / 2 + 0.35) * size)
            list.append(.drawText(text, font, origin: origin, .black))
        }
    }
}
