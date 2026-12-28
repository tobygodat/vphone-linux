import Foundation
import SwiftUI
import UIKit

struct AttributedRuns: View {
    let message: AttributedString = {
        let source = NSMutableAttributedString(string: "🎒 Café")
        let orange = UIColor(red: 1, green: 0.4, blue: 0.2, alpha: 1)
        source.addAttributes([.foregroundColor: orange, .underlineStyle: 1], range: NSRange(location: 3, length: 4))
        let link = URL(string: "https://example.org/walk")!
        source.addAttributes([.link: link, NSAttributedString.Key("LocalMarker"): 1], range: NSRange(location: 0, length: 2))
        let text = try! AttributedString(source, including: \.swiftUI)
        precondition(String(text.characters) == source.string)
        precondition(text.runs.first?.link == link)
        precondition(text.runs.first?.foregroundColor == nil)
        precondition(text.runs.last?.foregroundColor == Color(orange))
        precondition(text.runs.last?.underlineStyle == .single)
        return text
    }()

    var body: some View { Text(message) }
}
