import SwiftUI

struct ImageCards: View {
    var body: some View {
        VStack {
            Text("Cards")
            Image("badge").foregroundStyle(.red)
            Image("damaged")
            Image("wide").resizable().scaledToFit().frame(width: 90, height: 90)
            ScrollView(.horizontal) {
                HStack {
                    VStack(alignment: .leading) {
                        ZStack(alignment: .bottom) {
                            Image("wide").resizable().scaledToFill().frame(width: 90, height: 90)
                            HStack {
                                Text("L")
                                Spacer()
                                Text("R")
                            }
                        }
                        .clipped()
                        Text("Caption").frame(width: 240)
                    }
                }
            }
            .frame(height: 150)
        }
    }
}
