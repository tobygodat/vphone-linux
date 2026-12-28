import SwiftUI
import UIKit

@main struct SymbolMarks: App {
    var body: some Scene {
        WindowGroup {
            VStack(spacing: 16) {
                Text("Symbols")
                HStack(spacing: 24) {
                    Image(systemName: "chart.bar.fill").foregroundStyle(.red)
                    Image(systemName: "heart.fill").foregroundStyle(.green)
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.white)
                }
                .font(.system(size: 64))
                .padding()
                .background(LinearGradient(colors: [.indigo, .blue], startPoint: .leading, endPoint: .trailing))
                HStack(spacing: 24) {
                    Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.hierarchical).foregroundStyle(.red)
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.red, .green)
                    Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.multicolor)
                }
                .font(.system(size: 64))
                HStack(spacing: 24) {
                    Icon(name: "chart.bar.fill").frame(width: 64, height: 64)
                    Icon(name: "checkmark.circle.fill").frame(width: 64, height: 64)
                }
                .padding()
                .background(Color.indigo)
                Image(systemName: "exclamationmark.triangle.fill")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 50, height: 50)
                    .foregroundStyle(.secondary)
                    .shadow(radius: 10)
            }
        }
    }
}

struct Icon: UIViewRepresentable {
    let name: String
    func makeUIView(context: Context) -> UIImageView {
        let view = UIImageView(image: UIImage(systemName: name))
        view.tintColor = .white
        return view
    }
    func updateUIView(_ view: UIImageView, context: Context) {}
}
