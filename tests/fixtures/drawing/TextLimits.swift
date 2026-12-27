import SwiftUI

struct Box: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View { Color.gray.accessibilityElement().accessibilityLabel(name) }
}

/// Three lines, so that no width decides where they break.
private let three = "A\nB\nC"
private let long = "One two three four five six seven eight nine ten eleven twelve"

struct TextLimits: View {
    @State private var page = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button("Next") { page += 1 }
            switch page {
            case 0:
                Text(three).background(Box("a none"))
                Text(three).lineLimit(1).background(Box("b one"))
                Text(three).lineLimit(2).background(Box("c two"))
                Text(three).lineLimit(nil).background(Box("d nil"))
                Text("A").lineLimit(3, reservesSpace: true).background(Box("e reserved"))
                Text("A").lineLimit(2...4).background(Box("f range"))
                Text(three).lineLimit(...2).background(Box("g up to"))
                Text(three).lineLimit(1).lineLimit(3).background(Box("h inner wins"))
                VStack { Text(three).background(Box("i inherits")) }.lineLimit(2)
                VStack { Text(three).lineLimit(nil).background(Box("j lifted")) }.lineLimit(1)
            case 1:
                Text(long).frame(width: 120).background(Box("a wraps"))
                Text(long).lineLimit(2).frame(width: 120).background(Box("b cut"))
                Text(long).lineLimit(1).background(Box("c one line"))
                Text(long).lineLimit(1).minimumScaleFactor(0.5).background(Box("d shrinks"))
                Text(long).lineLimit(2).fixedSize(horizontal: false, vertical: true).background(Box("e fixed"))
                Text(three).lineSpacing(6).background(Box("f spaced"))
                HStack(alignment: .firstTextBaseline) {
                    Text("Large").font(.largeTitle).background(Box("g large"))
                    Text("small").font(.caption).background(Box("g small"))
                    Box("g box").frame(width: 20, height: 20)
                }
                HStack(alignment: .lastTextBaseline) {
                    Text("Large").font(.largeTitle).background(Box("h large"))
                    Text("x\ny").font(.caption).background(Box("h two"))
                }
            default:
                Text("bold it").bold(false).background(Box("a not bold"))
                Text("Upper").textCase(.uppercase)
                Text("one") + Text(" two").bold()
                Text("under").underline().strikethrough()
            }
        }
    }
}
