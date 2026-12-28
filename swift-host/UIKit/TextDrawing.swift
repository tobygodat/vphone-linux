@_spi(Resources) import CoreGraphics
@_spi(Resources) import SwiftUI

public struct NSStringDrawingOptions: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let usesLineFragmentOrigin = Self(rawValue: 1), usesFontLeading = Self(rawValue: 2)
    public static let usesDeviceMetrics = Self(rawValue: 8), truncatesLastVisibleLine = Self(rawValue: 32)
}
open class NSStringDrawingContext: NSObject {
    open var minimumScaleFactor: CGFloat = 0
    open var actualScaleFactor: CGFloat { 1 }
    open var totalBounds: CGRect { .zero }
}

/// The host follows `alignment` and `lineSpacing` when it draws, and keeps the rest.
open class NSParagraphStyle: NSObject, @unchecked Sendable {
    public fileprivate(set) var alignment = NSTextAlignment.natural
    public fileprivate(set) var lineBreakMode = NSLineBreakMode.byWordWrapping
    public fileprivate(set) var lineSpacing: CGFloat = 0, paragraphSpacing: CGFloat = 0, lineHeightMultiple: CGFloat = 0
    public fileprivate(set) var minimumLineHeight: CGFloat = 0, maximumLineHeight: CGFloat = 0
    public fileprivate(set) var headIndent: CGFloat = 0, tailIndent: CGFloat = 0, firstLineHeadIndent: CGFloat = 0
    open class var `default`: NSParagraphStyle { NSParagraphStyle() }
    public override init() {}

    fileprivate func take(_ other: NSParagraphStyle) {
        (alignment, lineBreakMode) = (other.alignment, other.lineBreakMode)
        (lineSpacing, paragraphSpacing, lineHeightMultiple) = (other.lineSpacing, other.paragraphSpacing, other.lineHeightMultiple)
        (minimumLineHeight, maximumLineHeight) = (other.minimumLineHeight, other.maximumLineHeight)
        (headIndent, tailIndent, firstLineHeadIndent) = (other.headIndent, other.tailIndent, other.firstLineHeadIndent)
    }
    open override func copy() -> Any { mutableCopy() }
    open override func mutableCopy() -> Any {
        let copy = NSMutableParagraphStyle()
        copy.take(self)
        return copy
    }
}
open class NSMutableParagraphStyle: NSParagraphStyle, @unchecked Sendable {
    public override var alignment: NSTextAlignment { get { super.alignment } set { super.alignment = newValue } }
    public override var lineBreakMode: NSLineBreakMode { get { super.lineBreakMode } set { super.lineBreakMode = newValue } }
    public override var lineSpacing: CGFloat { get { super.lineSpacing } set { super.lineSpacing = newValue } }
    public override var paragraphSpacing: CGFloat { get { super.paragraphSpacing } set { super.paragraphSpacing = newValue } }
    public override var lineHeightMultiple: CGFloat { get { super.lineHeightMultiple } set { super.lineHeightMultiple = newValue } }
    public override var minimumLineHeight: CGFloat { get { super.minimumLineHeight } set { super.minimumLineHeight = newValue } }
    public override var maximumLineHeight: CGFloat { get { super.maximumLineHeight } set { super.maximumLineHeight = newValue } }
    public override var headIndent: CGFloat { get { super.headIndent } set { super.headIndent = newValue } }
    public override var tailIndent: CGFloat { get { super.tailIndent } set { super.tailIndent = newValue } }
    public override var firstLineHeadIndent: CGFloat { get { super.firstLineHeadIndent } set { super.firstLineHeadIndent = newValue } }
    open func setParagraphStyle(_ style: NSParagraphStyle) { take(style) }
}

extension NSAttributedString.Key {
    public static let paragraphStyle = Self(rawValue: "NSParagraphStyle")
}

public typealias _TextAttributes = [NSAttributedString.Key: Any]

/// A text in lines, with the widths that the host measures its own texts with.
private struct Lettering {
    struct Letter {
        let character: Character
        let run: Int
        let width: CGFloat
    }
    struct Line {
        var letters: ArraySlice<Letter>
        var width: CGFloat { letters.reduce(0) { $0 + $1.width } }
    }
    let runs: [(font: UIFont, attributes: _TextAttributes)]
    let lines: [Line]
    let paragraph: NSParagraphStyle?

    init(_ parts: [(text: String, attributes: _TextAttributes)], room: CGFloat = .infinity) {
        // Without a font Apple takes Helvetica at this size.
        runs = parts.map { ($0.attributes[.font] as? UIFont ?? .systemFont(ofSize: 12), $0.attributes) }
        paragraph = parts.lazy.compactMap { $0.attributes[.paragraphStyle] as? NSParagraphStyle }.first
        var letters: [Letter] = []
        for (index, part) in parts.enumerated() {
            let characters = Array(part.text), kern = Lettering.number(part.attributes[.kern])
            let widths = Font(runs[index].font)._widths(characters)
            letters += zip(characters, widths).map { Letter(character: $0, run: index, width: $0.isNewline ? 0 : CGFloat($1) + kern) }
        }
        lines = Self.broken(letters, room)
    }

    static func number(_ value: Any?) -> CGFloat {
        switch value {
        case let value as CGFloat: value
        case let value as Int: CGFloat(value)
        case let value as Float: CGFloat(value)
        case let value as NSNumber: CGFloat(value.doubleValue)
        default: 0
        }
    }

    private static func broken(_ letters: [Letter], _ room: CGFloat) -> [Line] {
        var lines: [Line] = [], start = 0, gap: Int?, wide: CGFloat = 0
        for (index, letter) in letters.enumerated() {
            if letter.character.isNewline {
                lines.append(Line(letters: letters[start..<index]))
                (start, gap, wide) = (index + 1, nil, 0)
                continue
            }
            if letter.character.isWhitespace { gap = index + 1 } else if wide + letter.width > room + 0.01, index > start {
                let cut = gap ?? index
                var line = letters[start..<cut]
                while line.last?.character.isWhitespace == true { line.removeLast() }
                lines.append(Line(letters: line))
                (start, gap, wide) = (cut, nil, letters[cut..<index].reduce(0) { $0 + $1.width })
            }
            wide += letter.width
        }
        return lines + [Line(letters: letters[start...])]
    }

    private func fonts(_ line: Line) -> [UIFont] {
        let used = Set(line.letters.map(\.run)).map { runs[$0].font }
        return used.isEmpty ? Array(runs.prefix(1).map(\.font)) : used
    }
    private func height(_ line: Line) -> CGFloat { fonts(line).map(\.lineHeight).max() ?? 0 }
    private func ascender(_ line: Line) -> CGFloat { fonts(line).map(\.ascender).max() ?? 0 }

    var size: CGSize {
        guard !runs.isEmpty else { return .zero }
        return CGSize(width: lines.map(\.width).max() ?? 0,
                      height: lines.reduce(0) { $0 + height($1) } + CGFloat(lines.count - 1) * (paragraph?.lineSpacing ?? 0))
    }

    /// `box` starts at the top left. Lines below its end are left out.
    func draw(in box: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        var top = box.minY
        for line in lines where top < box.maxY {
            let free = box.width.isFinite ? box.width - line.width : 0
            let x = switch paragraph?.alignment ?? .natural {
            case .center: box.minX + free / 2
            case .right: box.minX + free
            default: box.minX
            }
            draw(line, at: CGPoint(x: x, y: top + ascender(line)), context)
            top += height(line) + (paragraph?.lineSpacing ?? 0)
        }
    }

    func draw(_ line: Line, at start: CGPoint, _ context: CGContext) {
        var x = start.x, rest = line.letters
        while let first = rest.first {
            let piece = rest.prefix { $0.run == first.run }
            rest = rest.dropFirst(piece.count)
            let (font, attributes) = runs[first.run], width = piece.reduce(0) { $0 + $1.width }
            let color = attributes[.foregroundColor] as? UIColor ?? .black
            func bar(_ color: UIColor, _ y: CGFloat, _ height: CGFloat) {
                context.saveGState()
                context.setFillColor(color.cgColor)
                context.fill(CGRect(x: x, y: y, width: width, height: height))
                context.restoreGState()
            }
            if let back = attributes[.backgroundColor] as? UIColor { bar(back, start.y - font.ascender, font.lineHeight) }
            context.drawText(String(piece.map(\.character)), at: CGPoint(x: x, y: start.y), width: width, size: font.pointSize,
                             weight: font.look.weight.number, isItalic: font.look.isItalic, design: font.look.design.rawValue, color: color.cgColor)
            let thick = max(1, font.pointSize / 16)
            if Self.number(attributes[.underlineStyle]) != 0 { bar(color, start.y + thick, thick) }
            if Self.number(attributes[.strikethroughStyle]) != 0 { bar(color, start.y - font.pointSize * 0.28, thick) }
            x += width
        }
    }
}

extension UIFont.Weight {
    /// As CSS counts weights.
    fileprivate var number: Int {
        let names = ["Ultralight", "Thin", "Light", "Regular", "Medium", "Semibold", "Bold", "Heavy", "Black"]
        return ((names.firstIndex(of: name) ?? 3) + 1) * 100
    }
}

private func draw(_ parts: [(String, _TextAttributes)], with rect: CGRect, _ options: NSStringDrawingOptions) {
    if options.contains(.usesLineFragmentOrigin) { return Lettering(parts, room: rect.width).draw(in: rect) }
    // Without that option the place is the baseline of a single line.
    guard let context = UIGraphicsGetCurrentContext() else { return }
    let lettering = Lettering(parts)
    if let line = lettering.lines.first { lettering.draw(line, at: rect.origin, context) }
}
private func bounds(_ parts: [(String, _TextAttributes)], with size: CGSize, _ options: NSStringDrawingOptions) -> CGRect {
    let room = options.contains(.usesLineFragmentOrigin) && size.width > 0 ? size.width : .infinity
    return CGRect(origin: .zero, size: Lettering(parts, room: room).size)
}

// Without a context the drawing does nothing, as on Apple.
extension String {
    public func size(withAttributes attributes: [NSAttributedString.Key: Any]? = nil) -> CGSize { Lettering([(self, attributes ?? [:])]).size }
    public func draw(at point: CGPoint, withAttributes attributes: [NSAttributedString.Key: Any]? = nil) {
        Lettering([(self, attributes ?? [:])]).draw(in: CGRect(origin: point, size: CGSize(width: CGFloat.infinity, height: .infinity)))
    }
    public func draw(in rect: CGRect, withAttributes attributes: [NSAttributedString.Key: Any]? = nil) {
        Lettering([(self, attributes ?? [:])], room: rect.width).draw(in: rect)
    }
    public func draw(with rect: CGRect, options: NSStringDrawingOptions = [], attributes: [NSAttributedString.Key: Any]? = nil, context: NSStringDrawingContext?) {
        UIKit.draw([(self, attributes ?? [:])], with: rect, options)
    }
    public func boundingRect(
        with size: CGSize, options: NSStringDrawingOptions = [], attributes: [NSAttributedString.Key: Any]? = nil, context: NSStringDrawingContext?
    ) -> CGRect { bounds([(self, attributes ?? [:])], with: size, options) }
}

extension NSString {
    private var text: String { substring(from: 0) }
    public func size(withAttributes attributes: [NSAttributedString.Key: Any]? = nil) -> CGSize { text.size(withAttributes: attributes) }
    public func draw(at point: CGPoint, withAttributes attributes: [NSAttributedString.Key: Any]? = nil) { text.draw(at: point, withAttributes: attributes) }
    public func draw(in rect: CGRect, withAttributes attributes: [NSAttributedString.Key: Any]? = nil) { text.draw(in: rect, withAttributes: attributes) }
    public func draw(with rect: CGRect, options: NSStringDrawingOptions = [], attributes: [NSAttributedString.Key: Any]? = nil, context: NSStringDrawingContext?) {
        text.draw(with: rect, options: options, attributes: attributes, context: context)
    }
    public func boundingRect(
        with size: CGSize, options: NSStringDrawingOptions = [], attributes: [NSAttributedString.Key: Any]? = nil, context: NSStringDrawingContext?
    ) -> CGRect { text.boundingRect(with: size, options: options, attributes: attributes, context: context) }
}

extension NSAttributedString {
    private var parts: [(String, _TextAttributes)] {
        var parts: [(String, _TextAttributes)] = []
        enumerateAttributes(in: NSRange(location: 0, length: length)) { attributes, range, _ in
            parts.append((attributedSubstring(from: range).string, attributes))
        }
        return parts
    }
    public func size() -> CGSize { Lettering(parts).size }
    public func draw(at point: CGPoint) {
        Lettering(parts).draw(in: CGRect(origin: point, size: CGSize(width: CGFloat.infinity, height: .infinity)))
    }
    public func draw(in rect: CGRect) { Lettering(parts, room: rect.width).draw(in: rect) }
    public func draw(with rect: CGRect, options: NSStringDrawingOptions = [], context: NSStringDrawingContext?) { UIKit.draw(parts, with: rect, options) }
    public func boundingRect(with size: CGSize, options: NSStringDrawingOptions = [], context: NSStringDrawingContext?) -> CGRect {
        bounds(parts, with: size, options)
    }
}
