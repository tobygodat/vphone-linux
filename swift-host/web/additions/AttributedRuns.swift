import Foundation
import SwiftUIWebCore
import UIKitWebCore
import WebFoundation

extension AttributedString {
    public init(_ source: NSAttributedString, including scope: KeyPath<AttributeScopes, AttributeScopes.SwiftUIAttributes.Type>) throws {
        var result = AttributedString()
        let text = source.string as NSString
        source.enumerateAttributes(in: NSRange(location: 0, length: source.length)) { values, range, _ in
            var run = AttributedString(text.substring(with: range))
            for (key, value) in values {
                switch (key, value) {
                case (.foregroundColor, let color as UIColor): run.foregroundColor = Color(color)
                case (.font, let font as UIFont): run.font = Font(font)
                case (.link, let url as URL): run.link = url
                case (.link, let url as String): run.link = URL(string: url)
                case (.underlineStyle, let style as Int) where style == 1: run.underlineStyle = .single
                case (.strikethroughStyle, let style as Int) where style == 1: run.strikethroughStyle = .single
                case (.kern, let amount as NSNumber): run.kern = CGFloat(amount.doubleValue)
                case (.baselineOffset, let amount as NSNumber): run.baselineOffset = CGFloat(amount.doubleValue)
                default: _vphoneReport("AttributedString", "unsupported attributes were omitted")
                }
            }
            result.append(run)
        }
        self = result
    }
}
