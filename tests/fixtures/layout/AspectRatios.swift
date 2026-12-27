import SwiftUI

struct Box: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View { Color.gray.accessibilityElement().accessibilityLabel(name) }
}

struct AspectRatios: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Box("a fit 2 in 100 by 100").aspectRatio(2, contentMode: .fit).frame(width: 100, height: 100)
            Box("b fill 2 in 60 by 60").aspectRatio(2, contentMode: .fill).frame(width: 60, height: 60)
            Box("c fit 0.5 in 100 by 60").aspectRatio(0.5, contentMode: .fit).frame(width: 100, height: 60, alignment: .leading)
            HStack(spacing: 0) {
                Box("d square").aspectRatio(1, contentMode: .fit)
                Box("d square 2").aspectRatio(1, contentMode: .fit)
                Box("d wide").aspectRatio(2, contentMode: .fit)
            }.frame(width: 200, height: 60)
            Text("e text ratio 1").aspectRatio(1, contentMode: .fit)
            Box("f no ratio").aspectRatio(contentMode: .fit).frame(width: 100, height: 60)
            Image(systemName: "star").resizable().aspectRatio(contentMode: .fit)
                .accessibilityElement().accessibilityLabel("g star fit").frame(width: 100, height: 40)
            Box("h ratio by width").aspectRatio(4, contentMode: .fit)
        }
    }
}
