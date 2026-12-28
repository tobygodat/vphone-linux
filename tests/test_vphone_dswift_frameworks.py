"""Check the stand-ins for frameworks that only do their work on a phone."""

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
    from support import FRAMEWORKS, Support, rewrite


class Choice(unittest.TestCase):
    def modules(self, text):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "App.swift"
            path.write_text(text)
            return Support([path]).modules

    def test_only_apps_that_import_a_framework_get_it(self):
        self.assertFalse(set(FRAMEWORKS) & set(self.modules("import SwiftUI\n// CoreLocation, os, MapKit\nlet cost = 1\n")))
        for name, base in FRAMEWORKS.items():
            with self.subTest(name):
                modules = self.modules(f"import SwiftUI\nimport {name}\n")
                self.assertLessEqual({name, *base}, set(modules))
                self.assertLessEqual(set(modules) & set(FRAMEWORKS), {name, *base})

    def test_a_part_of_os_becomes_os_in_the_same_place(self):
        self.assertEqual(rewrite("import os.log; x"), "import os    ; x")


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class Frameworks(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)
        cls.env = dict(os.environ, XDG_CACHE_HOME=str(cls.base / "cache"))

    def run_app(self, source, steps):
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "App.swift").write_text(source)
        (work / "checks.json").write_text(json.dumps({"check": steps}))
        result = subprocess.run([ROOT / "vphone", "swift", work / "App.swift", "--view", "Root", "--checks", work / "checks.json", "--output", work / "out"],
                                env=self.env, text=True, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        return result.stdout, (work / "out/swift-host/0001/app.log").read_text().splitlines()

    def test_location_is_refused(self):
        output, log = self.run_app("""import SwiftUI
import CoreLocation
import CoreLocationUI
final class Finder: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var said = "waiting"
    let manager = CLLocationManager()
    override init() { super.init(); manager.delegate = self }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { print("status \\(manager.authorizationStatus.rawValue)") }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if let error = error as? CLError, error.code == .denied { said = error.localizedDescription }
    }
}
struct Root: View {
    @StateObject private var finder = Finder()
    @State private var place = "no place"
    var body: some View { VStack {
        Text(finder.said)
        Text(place)
        Button("Ask") { finder.manager.requestWhenInUseAuthorization() }
        LocationButton(.shareCurrentLocation) { finder.manager.requestLocation() }
        Button("Search") { CLGeocoder().geocodeAddressString("Oslo") { found, error in place = "\\(found == nil) \\((error as? CLError)?.code == .network)" } }
        Text("\\(Int(CLLocation(latitude: 0, longitude: 0).distance(from: CLLocation(latitude: 0, longitude: 1)) / 1000)) km")
    } }
}""", [["expect", "111 km"], ["tap", "Ask"], ["tap", "Share Current Location"],
       ["eventually", "The operation couldn’t be completed. (kCLErrorDomain error 1.)", "5000"], ["tap", "Search"], ["eventually", "true true", "5000"]])
        self.assertEqual(log[:2], ["status 0", "status 2"])
        for line in ("CLLocationManager.requestWhenInUseAuthorization: there is no location, so permission was refused",
                     "CLLocationManager.requestLocation: there is no location, so it failed with CLError.denied",
                     "CLGeocoder: there are no maps to search, so it failed with CLError.network"):
            self.assertIn("Not real: " + line, output)

    def test_a_map_lists_what_is_on_it(self):
        output, _ = self.run_app("""import SwiftUI
import MapKit
struct Spot: Identifiable { let id: Int; let name: String; let at: CLLocationCoordinate2D }
let spots = [Spot(id: 1, name: "Cafe", at: .init(latitude: 40, longitude: -74)), Spot(id: 2, name: "Park", at: .init(latitude: 41, longitude: -73))]
struct Old: UIViewRepresentable {
    func makeUIView(context: Context) -> MKMapView { MKMapView(frame: .zero) }
    func updateUIView(_ view: MKMapView, context: Context) {
        view.setRegion(MKCoordinateRegion(center: spots[1].at, span: MKCoordinateSpan(latitudeDelta: 0.1, longitudeDelta: 0.1)), animated: true)
    }
}
struct Root: View {
    @State private var tapped = "none"
    @State private var region = MKCoordinateRegion(center: spots[0].at, span: MKCoordinateSpan(latitudeDelta: 1, longitudeDelta: 1))
    var body: some View { VStack {
        Map(initialPosition: .region(region)) {
            ForEach(spots) { spot in Annotation(spot.name, coordinate: spot.at) { Button("Open \\(spot.name)") { tapped = spot.name } } }
            if tapped != "none" { MapPolyline(coordinates: spots.map(\\.at)).stroke(.blue, lineWidth: 5) }
            Marker("Home", coordinate: spots[0].at).tint(.red)
        }
        Map(coordinateRegion: $region, annotationItems: spots) { spot in MapAnnotation(coordinate: spot.at) { Text("At \\(spot.name)") } }
        Old()
        Text("Tapped \\(tapped)")
        Button("Drive") { let item = MKMapItem(placemark: MKPlacemark(coordinate: spots[0].at)); item.name = "Cafe"; item.openInMaps() }
    } }
}""", [["expect", "40.0000, -74.0000"], ["expect", "41.0000, -73.0000"], ["expect", "Home"], ["expect", "At Park"],
       ["tap", "Open Cafe"], ["expect", "Tapped Cafe"], ["tap", "Drive"], ["did", "maps", "Cafe"]])
        for line in ("Map: a placeholder lists what is on the map, without the map", "MKMapView: a placeholder names the place, without the map",
                     "MKMapItem.openInMaps: the Maps app did not open"):
            self.assertIn("Not real: " + line, output)

    def test_system_log_messages_are_accepted_and_not_printed(self):
        output, log = self.run_app("""import SwiftUI
import OSLog
let logger = Logger(subsystem: "a", category: "b")
struct Root: View {
    let lock = OSAllocatedUnfairLock(initialState: 1)
    var body: some View { Button("Log") {
        logger.info("secret \\(1.5, format: .fixed(precision: 2)) \\("x", privacy: .public)")
        os_log("secret %d", 3)
        let count: Int = lock.withLock { $0 += 1; return $0 }
        print(count)
    } }
}""", [["tap", "Log"], ["expect", "Log"]])
        self.assertEqual(log, ["2"])
        self.assertNotIn("Not real", output)

    def test_a_web_view_names_its_page(self):
        output, log = self.run_app("""import SwiftUI
import WebKit
import AudioToolbox
final class Steps: NSObject, WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        print("policy \\(action.request.url!.absoluteString)")
        decisionHandler(action.request.url!.host == "blocked.example" ? .cancel : .allow)
    }
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { print("start") }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { print("fail \\((error as? URLError)?.code.rawValue ?? 0)") }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { print("finish \\(webView.title ?? "-")") }
}
struct Page: UIViewRepresentable {
    let view: WKWebView
    let steps = Steps()
    func makeCoordinator() -> Steps { steps }
    func makeUIView(context: Context) -> WKWebView { view.navigationDelegate = context.coordinator; return view }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
struct Root: View {
    @State private var view = WKWebView()
    @State private var said = "ready"
    var body: some View { VStack {
        Page(view: view)
        Text(said)
        Button("Site") { view.load(URLRequest(url: URL(string: "https://a.example/x")!)); AudioServicesPlaySystemSound(1003) }
        Button("Blocked") { view.load(URLRequest(url: URL(string: "https://blocked.example")!)) }
        Button("HTML") { view.loadHTMLString("<title>Hello</title>", baseURL: nil) }
        Button("Script") { view.evaluateJavaScript("1") { _, error in said += error != nil ? " error" : " ran" } }
    } }
}""", [["tap", "Site"], ["expect", "https://a.example/x"], ["tap", "Script"], ["eventually", "ready error", "5000"], ["tap", "Blocked"], ["tap", "HTML"],
       ["tap", "Script"], ["expect", "about:blank"], ["eventually", "ready error error", "5000"]])
        self.assertEqual(log, ["policy https://a.example/x", "start", "fail -1009", "policy about:blank", "start", "finish Hello"])
        for line in ("WKWebView.load: the page was not loaded, as if offline", "WKWebView.loadHTMLString: the HTML was not drawn",
                     "WKWebView.evaluateJavaScript: no JavaScript ran", "AudioServicesPlaySystemSound: there is no sound or vibration"):
            self.assertIn("Not real: " + line, output)

    def test_notifications_are_refused_and_kept(self):
        output, _ = self.run_app("""import SwiftUI
import UserNotifications
struct Root: View {
    @State private var said = "ready"
    let center = UNUserNotificationCenter.current()
    var body: some View { VStack {
        Text(said)
        Button("Ask") { center.requestAuthorization(options: [.alert, .sound]) { granted, _ in said = "granted \\(granted)" } }
        Button("Status") { center.getNotificationSettings { said = "status \\($0.authorizationStatus.rawValue)" } }
        Button("Plan") {
            let content = UNMutableNotificationContent()
            content.title = "Drink"
            content.sound = .default
            center.add(UNNotificationRequest(identifier: "a", content: content, trigger: UNTimeIntervalNotificationTrigger(timeInterval: 60, repeats: true)))
            content.title = "changed later"
        }
        Button("Pending") { Task { said = await center.pendingNotificationRequests().map { $0.content.title }.joined() + "!" } }
        Button("Clear") { center.removePendingNotificationRequests(withIdentifiers: ["a"]) }
    } }
}""", [["tap", "Ask"], ["eventually", "granted false", "5000"], ["tap", "Status"], ["eventually", "status 1", "5000"], ["tap", "Plan"],
       ["tap", "Pending"], ["eventually", "Drink!", "5000"], ["tap", "Clear"], ["tap", "Pending"], ["eventually", "!", "5000"]])
        for line in ("requestAuthorization: permission was refused", "add: the notification is never shown"):
            self.assertIn("Not real: UNUserNotificationCenter." + line, output)

    def test_sound_and_speech_end_at_once(self):
        output, _ = self.run_app("""import SwiftUI
import AVFoundation
final class Sounds: NSObject, ObservableObject, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
    @Published var said = "ready"
    let speech = AVSpeechSynthesizer()
    var player: AVAudioPlayer?
    func play() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        player = try? AVAudioPlayer(data: Data([1]))
        player?.delegate = self
        player?.play()
        said = "playing \\(player!.isPlaying)"
    }
    func say() {
        speech.delegate = self
        speech.speak(AVSpeechUtterance(string: "Hello"))
        speech.speak(AVSpeechUtterance(string: "you"))
    }
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) { said = "played \\(player.isPlaying)" }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { if !synthesizer.isSpeaking { said = "said \\(utterance.speechString)" } }
}
struct Root: View {
    @StateObject private var sounds = Sounds()
    @State private var player = AVPlayer(url: URL(string: "https://a.example/song.mp3")!)
    @State private var camera = "camera?"
    var body: some View { VStack {
        Text(sounds.said)
        Text(camera)
        Button("Play") { sounds.play() }
        Button("Say") { sounds.say() }
        Button("Stream") { player.play(); camera = "rate \\(player.rate) \\(player.currentItem!.duration.seconds.isNaN)" }
        Button("Camera") { AVCaptureDevice.requestAccess(for: .video) { camera = "camera \\($0)" } }
    } }
}""", [["tap", "Play"], ["expect", "playing true"], ["eventually", "played false", "5000"], ["tap", "Say"], ["eventually", "said you", "5000"],
       ["tap", "Stream"], ["expect", "rate 1.0 true"], ["tap", "Camera"], ["eventually", "camera false", "5000"]])
        for line in ("AVAudioPlayer.play: there is no sound, and it ended at once", "AVSpeechSynthesizer.speak: there is no sound, and the text ended at once",
                     "AVPlayer.play: nothing plays and the time stands still", "AVCaptureDevice.requestAccess: there is no camera or microphone, so permission was refused"):
            self.assertIn("Not real: " + line, output)


if __name__ == "__main__":
    unittest.main()
