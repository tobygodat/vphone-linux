import SwiftUI

@main struct BirdLog: App {
    var body: some Scene { WindowGroup { LogView() } }
}

struct LogView: View {
    @State private var birds = Bird.bundled()
    @State private var weather = "not loaded"

    private var total: Int { birds.reduce(0) { $0 + $1.count } }

    var body: some View {
        ZStack {
            Color(.fieldPaper).edgesIgnoringSafeArea(.all)
            VStack(spacing: 12) {
                Image(.heron)
                Text("Bird log").font(.title).foregroundStyle(.marsh)
                Text("\(total) birds").accessibilityIdentifier("total")
                Text("\(total) in \(birds.count) places")
                Text("\(birds[0].name) seen by \("Ana")")
                Image("marsh-photo").resizable().scaledToFill().frame(width: 180, height: 60)
                Button(action: { birds[0].count += 1 }) {
                    HStack {
                        Image(.Icons.feather).resizable().frame(width: 20, height: 20)
                        Text("Add one")
                    }
                }
                .foregroundColor(Color("ReedColor"))
                HStack {
                    Text(String(localized: "tip.title")).bold()
                    Text(verbatim: Tip.today)
                }
                Text(NSLocalizedString("share", tableName: "Legacy", comment: "")).foregroundStyle(Color("Signal"))
                Button("Check weather") {
                    weather = "asking"
                    Task { weather = await Weather.latest() }
                }
                Text("weather")
                Text(verbatim: weather)
            }
        }
    }
}
