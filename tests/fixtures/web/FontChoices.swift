import SwiftUI

struct FontChoices: View {
    var body: some View {
        VStack(spacing: 12) {
            Text("Mountain 23").font(.custom("Futura", size: 24))
            Text("Mountain 23").font(.custom("Futura-CondensedExtraBold", size: 24))
            Text("Mountain 23").font(.custom("UnavailableSans", size: 24))
            Text("Mountain 23").font(.system(size: 24))
        }
    }
}
