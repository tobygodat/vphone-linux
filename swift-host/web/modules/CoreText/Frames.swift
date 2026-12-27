import UIKit
import VphoneFoundation

/// Text laid out in a box, drawn with UIKit's string drawing.
public final class CTFramesetter {
    let text: NSAttributedString
    init(_ text: NSAttributedString) {
        let copy = NSMutableAttributedString(attributedString: text)
        let whole = NSRange(location: 0, length: text.length)
        for key in [NSAttributedString.Key.foregroundColor, .strokeColor] {
            text.enumerateAttribute(key, in: whole) { value, range, _ in
                if let color = value as? CGColor { copy.addAttribute(key, value: UIColor(cgColor: color), range: range) }
            }
        }
        self.text = copy
    }
}

public final class CTFrame {
    let text: NSAttributedString, box: CGRect
    init(_ text: NSAttributedString, _ box: CGRect) { self.text = text; self.box = box }
}

public func CTFramesetterCreateWithAttributedString(_ text: NSAttributedString) -> CTFramesetter { CTFramesetter(text) }

public func CTFramesetterCreateFrame(_ setter: CTFramesetter, _ range: CFRange, _ path: CGPath, _ attributes: [String: Any]?) -> CTFrame {
    let all = range.length == 0 || range.location == 0 && range.length >= setter.text.length
    return CTFrame(all ? setter.text : setter.text.attributedSubstring(from: NSRange(location: range.location, length: range.length)), path.boundingBox)
}

@MainActor public func CTFramesetterSuggestFrameSizeWithConstraints(
    _ setter: CTFramesetter, _ range: CFRange, _ attributes: [String: Any]?, _ size: CGSize, _ fit: UnsafeMutablePointer<CFRange>?
) -> CGSize {
    fit?.pointee = CFRange(location: 0, length: setter.text.length)
    return setter.text.boundingRect(with: size, options: .usesLineFragmentOrigin, context: nil).size
}

/// Core Text's y axis points up.
@MainActor public func CTFrameDraw(_ frame: CTFrame, _ context: UIGraphicsRecordingContext) {
    context.saveGState()
    context.translateBy(x: 0, y: frame.box.minY + frame.box.maxY)
    context.scaleBy(x: 1, y: -1)
    UIGraphicsPushContext(context)
    frame.text.draw(in: frame.box)
    UIGraphicsPopContext()
    context.restoreGState()
}
