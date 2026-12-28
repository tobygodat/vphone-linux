import SwiftUI

extension Color {
    static var reed: Color { .orange }
}

extension ShapeStyle where Self == Color {
    static var signal: Color { .purple }
}

enum Palette {
    static let fieldPaper = "Paper"
}

struct CatalogNames: View {
    var marsh: String { "Marsh" }

    var body: some View {
        let fieldPaper = Palette.fieldPaper
        VStack {
            Text(marsh).foregroundColor(Color.marsh)
            Text(fieldPaper).foregroundColor(.fieldPaper)
            Text("Reed").foregroundColor(.reed)
            Text("Signal").foregroundStyle(.signal)
        }
    }
}
