"""Check apps that import CoreLocation or MapKit on Linux."""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
with patch.object(sys, "path", [str(ROOT / "swift-host"), *sys.path]):
    import layout
    from support import Support


class Choice(unittest.TestCase):
    def test_only_apps_that_import_them_get_them(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "App.swift"
            for line, modules in (("struct Map {} // MapKit", set()), ("import CoreLocation", {"CoreLocation"}),
                                  ("import CoreLocationUI", {"CoreLocation", "CoreLocationUI"}), ("import MapKit", {"CoreLocation", "MapKit", "UIKit"})):
                path.write_text(f"import SwiftUI\n{line}\n")
                self.assertEqual(set(Support([path]).modules) & {"CoreLocation", "CoreLocationUI", "MapKit", "UIKit"}, modules, line)


class Places(unittest.TestCase):
    def rect(self, *values):
        steps = [["spot", *values], ["frame", 200, 100, ["center", "center"]]]
        tree = [{"kind": "text", "ordered": True, "title": "Hi", "steps": steps}]
        self.assertEqual(len(list(layout.checked(tree))), 1)
        return layout.positions(tree)[0]["rect"]

    def test_an_anchor_goes_to_a_fraction_of_the_room(self):
        x, y, width, height = self.rect(0, 0, 0, 0)
        self.assertEqual(self.rect(0.25, 0.5, 0, 0), [x + 50, y + 50, width, height])
        self.assertEqual(self.rect(0.25, 0.5, 1, 1), [x + 50 - width, y + 50 - height, width, height])


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Apps(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)

    def run_app(self, source, steps):
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "Root.swift").write_text(source)
        (work / "check.json").write_text(json.dumps({"check": steps}))
        result = subprocess.run(
            [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
            cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(self.base / "cache")), capture_output=True, text=True, timeout=300)
        self.output = result.stdout + result.stderr
        self.assertEqual(result.returncode, 0, self.output)
        folder = work / "out/swift-host/0001"
        return json.loads((folder / "trace.json").read_text())["frames"], (folder / "app.log").read_text().splitlines()

    def test_values_match_apple(self):
        """The numbers are from LocationValues in tobygodat/swiftui-reference, recorded on iOS 27.2."""
        _, log = self.run_app("""import SwiftUI
import MapKit
let paris = CLLocationCoordinate2D(latitude: 48.8566, longitude: 2.3522)
let london = CLLocationCoordinate2D(latitude: 51.5074, longitude: -0.1278)
let sydney = CLLocationCoordinate2D(latitude: -33.8688, longitude: 151.2093)
func far(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
    CLLocation(latitude: a.latitude, longitude: a.longitude).distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
}
func show(_ values: Double...) { print(values.map { String(format: "%.6f", $0) }.joined(separator: " ")) }
struct Root: View {
    var body: some View { Text("ready").onAppear {
        show(far(paris, london), far(paris, sydney), far(london, sydney), far(paris, paris))
        show(far(.init(latitude: 0, longitude: 179.5), .init(latitude: 0, longitude: -179.5)), far(.init(latitude: 90, longitude: 0), .init(latitude: -90, longitude: 0)))
        for place in [paris, london, sydney] {
            let point = MKMapPoint(place)
            show(point.x, point.y, point.coordinate.latitude, point.coordinate.longitude, MKMapPointsPerMeterAtLatitude(place.latitude))
        }
        let square = MKCoordinateRegion(center: paris, latitudinalMeters: 1000, longitudinalMeters: 1000).span
        show(square.latitudeDelta, square.longitudeDelta, MKCoordinateRegion(.world).span.latitudeDelta, MKCircle(center: paris, radius: 1000).boundingMapRect.width)
        let line = MKPolyline(coordinates: [paris, london], count: 2)
        show(line.coordinate.latitude, line.coordinate.longitude)
        let centre = CLCircularRegion(center: paris, radius: 1000, identifier: "centre")
        print(centre.contains(.init(latitude: 48.8611, longitude: 2.3522)), centre.contains(.init(latitude: 48.8665, longitude: 2.3522)),
              centre == CLCircularRegion(center: london, radius: 5, identifier: "centre"),
              CLLocationCoordinate2DIsValid(.init(latitude: 90.1, longitude: 0)), CLLocationCoordinate2DIsValid(.init(latitude: .nan, longitude: 0)))
    } }
}""", [["expect", "ready"]])
        apple = [([343923.1, 16957527.2, 16989295.8, 0], 0.1), ([111319.5, 20003920.3], 20), ([135971655.4, 92349421.3, 48.8566, 2.3522, 10.1914], 0.001),
                 ([134122433.4, 89261640.3, 51.5074, -0.1278, 10.7684], 0.001), ([246967554.1, 161086037.2, -33.8688, 151.2093, 8.0965], 0.001),
                 ([0.008992, 0.013627, 170.1023, 20382.9], None), ([50.2004, 1.1122], 0.0001)]
        for line, (values, delta) in zip(log, apple):
            for ours, value in zip(map(float, line.split()), values, strict=True):
                self.assertAlmostEqual(ours, value, delta=0.1 if abs(value) > 1e7 and delta == 0.001 else delta or max(1e-6, abs(value) * 1e-4))
        self.assertEqual(log[len(apple):], ["true false true false false"])

    def test_a_request_for_the_location_is_refused(self):
        _, log = self.run_app("""import SwiftUI
import CoreLocation
import CoreLocationUI
final class Model: NSObject, ObservableObject, CLLocationManagerDelegate {
    let manager = CLLocationManager()
    @Published var state = "waiting"
    override init() { super.init(); manager.delegate = self }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { print("status", manager.authorizationStatus.rawValue) }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) { state = "found" }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if (error as? CLError)?.code == .denied { state = "denied" }
    }
}
struct Root: View {
    @StateObject private var model = Model()
    @State private var place = "nowhere"
    var body: some View { VStack {
        Text(model.state)
        Text(place)
        LocationButton(.shareCurrentLocation) { model.manager.requestWhenInUseAuthorization(); model.manager.requestLocation() }
        Button("Look up") { CLGeocoder().geocodeAddressString("Paris") { places, error in place = places == nil ? "\\((error as! CLError).code)" : "found" } }
    } }
}""", [["expect", "waiting"], ["tap", "Share Current Location"], ["eventually", "denied", "5000"], ["tap", "Look up"], ["eventually", "network", "5000"]])
        self.assertEqual(log, ["status 0", "status 2"])
        for line in ("CLLocationManager: there is no location", "CLLocationManager.requestLocation: there is no location",
                     "CLGeocoder: no place can be looked up, so the request fails"):
            self.assertIn("Not real: " + line, self.output)

    def test_markers_stand_at_their_places(self):
        frames, _ = self.run_app("""import SwiftUI
import MapKit
struct Shop: Identifiable { let id: String; let coordinate: CLLocationCoordinate2D }
let shops = [Shop(id: "West", coordinate: .init(latitude: 0, longitude: -1)), Shop(id: "East", coordinate: .init(latitude: 0, longitude: 1))]
struct Root: View {
    @State private var camera = MapCameraPosition.region(MKCoordinateRegion(center: .init(), span: MKCoordinateSpan(latitudeDelta: 4, longitudeDelta: 4)))
    @State private var region = MKCoordinateRegion()
    @State private var chosen: String?
    @MapContentBuilder private var middle: some MapContent {
        Annotation("", coordinate: .init()) { Text("Middle") }
        MapCircle(center: .init(), radius: 1000).foregroundStyle(.blue.opacity(0.2)).stroke(.blue, lineWidth: 2)
        MapPolyline(coordinates: shops.map(\\.coordinate)).stroke(.red, lineWidth: 2)
    }
    var body: some View { VStack {
        Text("Chosen: \\(chosen ?? "none")")
        Map(position: $camera, selection: $chosen) {
            UserAnnotation()
            ForEach(shops) { shop in
                if shop.id == "West" { Marker(shop.id, systemImage: "house", coordinate: shop.coordinate).tint(.green).tag(shop.id) }
                else { Annotation(shop.id, coordinate: shop.coordinate) { Image(systemName: "star") }.tag(shop.id) }
            }
            middle
        }.mapStyle(.standard).mapControls { MapCompass() }.frame(width: 200, height: 200)
        Map(coordinateRegion: $region, annotationItems: shops) { shop in MapAnnotation(coordinate: shop.coordinate) { Text("Old " + shop.id) } }
            .frame(width: 100, height: 100)
            .onAppear { region = MKCoordinateRegion(center: .init(), span: .init(latitudeDelta: 4, longitudeDelta: 4)) }
        Button("Directions") { MKMapItem(placemark: MKPlacemark(coordinate: shops[1].coordinate)).openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving]) }
    } }
}""", [["expect", "Chosen: none"], ["tap", "West"], ["expect", "Chosen: West"], ["tap", "East"], ["expect", "Chosen: East"],
        ["tap", "Directions"], ["did", "open", "https://maps.apple.com/?daddr=0.0,1.0&dirflg=d"]])
        rects = {box["title"]: box["rect"] for box in layout.positions(frames[-1]["tree"]) if box.get("title")}
        center = lambda name: (rects[name][0] + rects[name][2] / 2, rects[name][1] + rects[name][3] / 2)
        self.assertAlmostEqual(center("Old East")[0] - center("Old West")[0], 50, delta=1)
        self.assertAlmostEqual(center("Old East")[0] - center("Middle")[0], 25, delta=1)
        self.assertIn("Not real: Map: a plain ground with the app's markers, without a map", self.output)
        self.assertIn("Not real: MapPolyline: the map is drawn without it", self.output)

    def test_a_reader_finds_places(self):
        self.run_app("""import SwiftUI
import MapKit
struct Root: View {
    private let paris = CLLocationCoordinate2D(latitude: 48.8566, longitude: 2.3522)
    @State private var shown = "nowhere"
    var body: some View {
        VStack(spacing: 0) {
            Text(shown).frame(height: 100)
            MapReader { map in
                VStack(spacing: 0) {
                    Map(initialPosition: .region(MKCoordinateRegion(center: paris, latitudinalMeters: 2000, longitudinalMeters: 2000)))
                        .frame(width: 300, height: 200)
                    Button("Find") { find(map) }
                }
            }
        }
    }
    private func find(_ map: MapProxy) {
        guard let here = map.convert(paris, to: .local), let there = map.convert(paris, to: .global),
              let back = map.convert(CGPoint(x: here.x, y: here.y - 50), from: .local), let side = map.convert(CGPoint(x: there.x + 50, y: there.y), from: .global)
        else { return shown = "lost" }
        // 200 points show 2000 meters, so 50 points are 500.
        let up = CLLocation(latitude: back.latitude, longitude: back.longitude).distance(from: CLLocation(latitude: paris.latitude, longitude: paris.longitude))
        let right = CLLocation(latitude: side.latitude, longitude: side.longitude).distance(from: CLLocation(latitude: paris.latitude, longitude: paris.longitude))
        let outside = map.convert(CGPoint(x: here.x, y: 500), from: .local) == nil, named = map.convert(here, from: .named("other")) == nil
        shown = "\\(Int(here.x)) \\(Int(here.y)) \\(there.y - here.y >= 100) \\(abs(up - 500) < 5) \\(abs(right - 500) < 5) \\(back.latitude > paris.latitude) \\(outside) \\(named)"
    }
}
""", [["tap", "Find"], ["expect", "150 100 true true true true true true"]])

    def test_a_map_view_asks_its_delegate(self):
        _, log = self.run_app("""import SwiftUI
import MapKit
struct Old: UIViewRepresentable {
    final class Coordinator: NSObject, MKMapViewDelegate {
        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard annotation is MKPointAnnotation else { return nil }
            let view = MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: "shop")
            view.glyphText = "S"
            return view
        }
        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) { print("chose", view.annotation?.title ?? "nothing") }
        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) { print("moved", mapView.region.center.latitude) }
        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer { MKPolylineRenderer(overlay: overlay) }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView(frame: .zero)
        map.delegate = context.coordinator
        let shop = MKPointAnnotation()
        shop.title = "Shop"
        shop.coordinate = CLLocationCoordinate2D(latitude: 10, longitude: 10)
        map.addAnnotation(shop)
        map.addOverlay(MKPolyline(coordinates: [shop.coordinate, .init()], count: 2))
        return map
    }
    func updateUIView(_ map: MKMapView, context: Context) {
        map.setRegion(MKCoordinateRegion(center: .init(latitude: 10, longitude: 10), span: .init(latitudeDelta: 1, longitudeDelta: 1)), animated: true)
    }
}
struct Root: View {
    @State private var late = false
    var body: some View { VStack { Old().frame(height: 200); Text(late ? "late" : "early") }.task { try? await Task.sleep(for: .milliseconds(50)); late = true } }
}""", [["tap", "Shop"], ["eventually", "late", "5000"]])
        self.assertEqual(sorted(log), ["chose Shop", "moved 10.0"])


if __name__ == "__main__":
    unittest.main()
