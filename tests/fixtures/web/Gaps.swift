import AVFoundation
import CoreData
import ImageIO
import MapKit
import SwiftUI
import WebKit

final class Page: UIViewController {
    let web = WKWebView()
    var heard: ((String) -> Void)?

    override func viewDidLoad() {
        super.viewDidLoad()
        web.addObserver(self, forKeyPath: "estimatedProgress", options: .new, context: nil)
    }

    override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?,
                               context: UnsafeMutableRawPointer?) {
        if keyPath == "estimatedProgress", change?[.newKey] is Double { heard?("Heard progress") }
    }
}

struct PageView: UIViewControllerRepresentable {
    let load: Bool
    let heard: (String) -> Void
    func makeUIViewController(context: Context) -> Page {
        let page = Page()
        page.heard = heard
        return page
    }
    func updateUIViewController(_ page: Page, context: Context) {
        if load { page.web.load(URLRequest(url: URL(string: "https://example.com")!)) }
    }
}

struct Bar: UIViewRepresentable {
    func makeUIView(context: Context) -> UISearchBar {
        let bar = UISearchBar()
        bar.backgroundImage = UIImage()
        return bar
    }
    func updateUIView(_ bar: UISearchBar, context: Context) {}
}

final class Counter: UIViewController {
    let button = UIButton(type: .system)
    let label = UILabel()
    override func viewDidLoad() {
        button.setTitle("Count", for: .normal)
        button.frame = CGRect(x: 0, y: 0, width: 100, height: 40)
        button.addTarget(self, action: #selector(count), for: .touchUpInside)
        label.text = "Counted 0"
        label.frame = CGRect(x: 120, y: 0, width: 150, height: 40)
        view.addSubview(button)
        view.addSubview(label)
    }
    @objc private func count() { label.text = "Counted 1" }
}

struct CounterView: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Counter { Counter() }
    func updateUIViewController(_ controller: Counter, context: Context) {}
}

struct Height: PreferenceKey {
    static let defaultValue = CGFloat.zero
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

extension View {
    func measure(_ action: @escaping (CGFloat) -> Void) -> some View {
        background(GeometryReader { Color.clear.preference(key: Height.self, value: $0.size.height) })
            .onPreferenceChange(Height.self, perform: action)
    }
}

extension CGFloat { var size: CGFloat { abs(self) } }

func < (lhs: NSNumber, rhs: NSNumber) -> Bool { lhs.compare(rhs) == .orderedAscending }

@main struct Gaps: App {
    @State private var load = false
    @State private var heard = "Nothing yet"
    @State private var place = "No place"
    @State private var height = CGFloat.zero

    var body: some Scene {
        WindowGroup {
            VStack(spacing: 0) {
                Text(heard)
                Text(place)
                Text("Height \(Int(height.size))").frame(height: 30).measure { height = $0 }
                Text(NSNumber(value: 1) < NSNumber(value: 2) ? "In order" : "Out of order")
                Button("Load") { load = true }
                PageView(load: load) { heard = $0 }.frame(height: 20)
                CounterView().frame(height: 40)
                Bar().frame(height: 64)
                MapReader { map in
                    Map(initialPosition: .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 48, longitude: 2),
                                                                    span: MKCoordinateSpan(latitudeDelta: 1, longitudeDelta: 1))))
                        .frame(width: 200, height: 200)
                        .overlay {
                            Button("Find") {
                                let found = map.convert(CGPoint(x: 100, y: 100), from: .local)
                                let back = found.flatMap { map.convert($0, to: .local) }
                                if let found, let back { place = String(format: "%.2f %.2f %.0f %.0f", found.latitude, found.longitude, back.x, back.y) }
                            }
                        }
                }
                Text("Length \(Int(length))")
                Text("Buses \(buses)")
                Text("Index \(index), side \(CGImagePropertyOrientation.right.rawValue)")
            }
        }
    }

    private var buses: String {
        let engine = AVAudioEngine(), one = AVAudioMixerNode(), two = AVAudioMixerNode(), mixer = AVAudioMixerNode()
        [one, two, mixer].forEach(engine.attach)
        engine.connect(one, to: mixer, format: nil)
        engine.connect(two, to: engine.outputConnectionPoints(for: two, outputBus: 0) + [AVAudioConnectionPoint(node: mixer, bus: mixer.nextAvailableInputBus)],
                       fromBus: 0, format: AVAudioFormat())
        let bus = engine.outputConnectionPoints(for: two, outputBus: 0).first?.bus ?? -1
        engine.disconnectNodeOutput(one)
        return "\(bus) then \(mixer.nextAvailableInputBus)"
    }

    private var index: String {
        let entity = NSEntityDescription(), name = NSAttributeDescription()
        entity.indexes = [NSFetchIndexDescription(name: "byName", elements: [NSFetchIndexElementDescription(property: name, collationType: .binary)])]
        return entity.indexes.map(\.name).joined()
    }

    private var length: Double {
        let movie = AVMutableComposition()
        let range = CMTimeRange(start: .zero, duration: CMTime(seconds: 2, preferredTimescale: 600))
        try? movie.insertTimeRange(range, of: AVAsset(url: URL(fileURLWithPath: "/none")), at: .zero)
        try? movie.insertTimeRange(range, of: AVAsset(url: URL(fileURLWithPath: "/none")), at: movie.duration)
        return movie.duration.seconds
    }
}

#Preview("Not compiled here") {
    Missing { "}" }
}
