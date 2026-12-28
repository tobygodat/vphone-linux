"""Apps that import Lottie or PhotosUI build, and the report says what is not real."""

import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "swift-host"))

import layout

WRAPPER = """import SwiftUI
import Lottie
struct LottieView: UIViewRepresentable {
    let name: String
    var loopMode: LottieLoopMode = .loop
    var done: () -> Void = {}
    let animationView = AnimationView()
    func makeUIView(context: UIViewRepresentableContext<LottieView>) -> UIView {
        let view = UIView(frame: .zero)
        animationView.animation = Animation.named(name)
        animationView.contentMode = .scaleAspectFit
        animationView.loopMode = loopMode
        animationView.backgroundBehavior = .pauseAndRestore
        animationView.play { if $0 { done() } }
        animationView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(animationView)
        NSLayoutConstraint.activate([
            animationView.heightAnchor.constraint(equalTo: view.heightAnchor),
            animationView.widthAnchor.constraint(equalTo: view.widthAnchor)
        ])
        return view
    }
    func updateUIView(_ uiView: UIView, context: UIViewRepresentableContext<LottieView>) {}
}
"""


class Packages(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory(prefix="vphone-lottie-")
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)
        cls.env = {**os.environ, "VPHONE_DATA_DIR": str(cls.base / "data")}

    def run_app(self, source, steps):
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "Main.swift").write_text(source)
        (work / "resources").mkdir()
        (work / "resources/wave.json").write_text(json.dumps({"v": "5.5.7", "w": 120, "h": 60, "fr": 30, "ip": 0, "op": 90, "layers": []}))
        (work / "check.json").write_text(json.dumps({"check": steps}))
        result = subprocess.run(
            [ROOT / "vphone", "swift", "Main.swift", "--view", "Root", "--checks", "check.json", "--resources", "resources", "--output", "out"],
            cwd=work, env=self.env, capture_output=True, text=True, timeout=240)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        return json.loads((work / "out/swift-host/0001/trace.json").read_text()), result.stdout

    def test_a_lottie_wrapper_keeps_its_room(self):
        trace, output = self.run_app(WRAPPER + """
            struct Root: View {
                @State private var ended = 0
                @State private var turned = false
                let change: Animation = .easeIn
                var body: some View {
                    VStack {
                        LottieView(name: "wave").frame(width: 200, height: 100).accessibilityLabel("Loop")
                        LottieView(name: "wave", loopMode: .playOnce) { ended += 1 }.frame(width: 50, height: 50)
                        LottieView(name: "missing", loopMode: .playOnce) { ended += 10 }.frame(width: 50, height: 50)
                        Text("Ended \\(ended)")
                        Text("\\(Int(LottieAnimation.named("wave")!.duration)) seconds")
                        Button("Turn") { withAnimation(change) { turned.toggle() } }
                    }
                }
            }
        """, [["eventually", "Ended 1", "1000"], ["expect", "3 seconds"], ["tap", "Turn"]])
        self.assertIn("Not real: LottieAnimationView: its room stays empty", output)
        ended = next(item for item in layout.positions(trace["frames"][-1]["tree"]) if item.get("title") == "Ended 1")
        self.assertGreaterEqual(ended["rect"][1], 200)

    def test_a_photos_picker_opens_an_empty_library(self):
        _, output = self.run_app("""import SwiftUI
import PhotosUI
struct Root: View {
    @State private var one: PhotosPickerItem?
    @State private var many: [PhotosPickerItem] = []
    @State private var isOpen = false
    var body: some View {
        VStack {
            PhotosPicker(selection: $one, matching: .images, photoLibrary: .shared()) { Text("Choose one") }
                .onChange(of: one) { item in Task { _ = try? await item?.loadTransferable(type: Data.self) } }
            PhotosPicker("Choose many", selection: $many, maxSelectionCount: 5, matching: .any(of: [.images, .livePhotos]))
            Button("Open") { isOpen = true }.photosPicker(isPresented: $isOpen, selection: $one, matching: .images)
            Text(one == nil && many.isEmpty ? "Nothing chosen" : "Chosen")
        }
    }
}""", [step for name in ("Choose one", "Choose many", "Open") for step in (["tap", name], ["expect", "Photos"], ["tap", "Cancel"], ["absent", "Cancel"])]
            + [["expect", "Nothing chosen"]])
        self.assertIn("Not real: PhotosPicker: there are no photos", output)


if __name__ == "__main__":
    unittest.main()
