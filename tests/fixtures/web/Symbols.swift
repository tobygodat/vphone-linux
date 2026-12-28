import SwiftUI
import UIKit

/// Symbols that the engine has no drawing for, in the ways that apps show them.
@main
struct SymbolsApp: App {
    private let known = ["cloud.sun.fill", "speaker.wave.3.fill", "multiply.circle.fill", "apps.iphone.badge.plus", "burst"]

    var body: some Scene {
        WindowGroup {
            VStack(spacing: 12) {
                HStack {
                    ForEach(known, id: \.self) { Image(systemName: $0) }
                }
                .font(.largeTitle)
                HStack {
                    ForEach([Font.Weight.thin, .regular, .black], id: \.self) { weight in
                        Image(systemName: "cloud.moon.fill").font(.system(size: 40, weight: weight))
                    }
                }
                HStack {
                    Image(systemName: "cloud.sun.fill").symbolRenderingMode(.multicolor).padding(6).background(.gray)
                    Image(systemName: "multiply.circle.fill").symbolRenderingMode(.hierarchical).foregroundStyle(.red)
                    Image(systemName: "multiply.circle.fill").foregroundStyle(.white, .green)
                    Image(systemName: "books.vertical.fill").foregroundStyle(LinearGradient(colors: [.red, .blue], startPoint: .top, endPoint: .bottom))
                }
                .font(.system(size: 40))
                Image(systemName: "trash.circle").resizable().scaledToFit().frame(width: 80, height: 60)
                Text("Mail \(Image(systemName: "mail.fill")) here")
                Image(uiImage: UIImage(systemName: "car.2.fill")!)
                Label("Apple", systemImage: "applelogo").font(.title)
                Image(systemName: "applelogo").resizable().frame(width: 120, height: 60)
                HStack {
                    Image(systemName: "no.such.symbol")
                    Text("Nothing beside me")
                }
            }
        }
    }
}
