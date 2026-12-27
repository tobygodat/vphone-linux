import CoreText
import QuartzCore
import SwiftUI
import UIKit

/// A layer that draws itself and animates a property of its own, as Lottie's do.
final class Gauge: CALayer {
    var level: CGFloat = 0 { didSet { _vphoneChanged("level", from: oldValue, to: level) } }
    var loops = false
    static var drawn: CGFloat = 0, looped: CGFloat = 0, animations = 0

    override class func needsDisplay(forKey key: String) -> Bool { key == "level" || super.needsDisplay(forKey: key) }

    override func action(forKey event: String) -> CAAction? {
        guard event == "level" else { return super.action(forKey: event) }
        let animation = CABasicAnimation(keyPath: event)
        animation.duration = 0.7
        animation.repeatCount = loops ? .infinity : 1
        Gauge.animations += 1
        return animation
    }

    override func draw(in context: CGContext) {
        let shown = _vphonePresented("level") ?? level
        if loops { Gauge.looped = shown } else { Gauge.drawn = shown }
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: bounds.width * shown, height: 10))
        let text = NSAttributedString(string: "Core Text", attributes: [.font: UIFont.systemFont(ofSize: 12), .foregroundColor: UIColor.blue.cgColor])
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)
        let path = CGPath(rect: CGRect(x: 0, y: 0, width: bounds.width, height: 20), transform: nil)
        CTFrameDraw(CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(text), CFRange(location: 0, length: 0), path, nil), context)
    }
}

struct GaugeView: UIViewRepresentable {
    let level: CGFloat
    var loops = false

    func makeUIView(context: Context) -> UIView {
        let view = UIView(), gauge = Gauge()
        gauge.frame = CGRect(x: 0, y: 0, width: 200, height: 40)
        gauge.loops = loops
        gauge.setNeedsDisplay()
        view.layer.addSublayer(gauge)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        for case let gauge as Gauge in view.layer.sublayers ?? [] { gauge.level = level }
    }
}

@main
struct LayersApp: App {
    @State private var level: CGFloat = 0.25
    @State private var steps = ""

    var body: some Scene {
        WindowGroup {
            VStack {
                GaugeView(level: level).frame(width: 200, height: 40)
                GaugeView(level: level, loops: true).frame(width: 200, height: 40)
                Button("Fill") { level = 1 }
                Button("Count") {
                    let moves = Gauge.looped > 0.25 && Gauge.looped < 1
                    steps = "\(Gauge.drawn) after \(Gauge.animations), the other \(moves ? "moves" : "stays at \(Gauge.looped)")"
                }
                Text("Level \(steps)")
            }
        }
    }
}
