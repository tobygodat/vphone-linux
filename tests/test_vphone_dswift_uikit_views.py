"""Check UIKit views and view controllers inside SwiftUI apps on Linux."""

import json
import os
import shutil
import subprocess
import sys
import tarfile
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
with patch.object(sys, "path", [str(ROOT / "swift-host"), *sys.path]):
    import layout
    from support import Support, rewrite

SHOW = """import SwiftUI
import UIKit
struct Show: UIViewRepresentable {
    let make: () -> UIView
    func makeUIView(context: Context) -> UIView { make() }
    func updateUIView(_ view: UIView, context: Context) {}
}
"""


class Choice(unittest.TestCase):
    def test_only_apps_that_import_safari_get_it(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "App.swift"
            path.write_text("import SwiftUI\nimport UIKit\n// SafariServices\n")
            self.assertNotIn("SafariServices", Support([path]).modules)
            path.write_text("import SwiftUI\nimport SafariServices\n")
            self.assertLessEqual({"SafariServices", "UIKit"}, set(Support([path]).modules))

    def test_the_linux_archive_has_every_module(self):
        with tempfile.TemporaryDirectory() as temp:
            archive = Path(temp) / "runner.tar.gz"
            subprocess.run([ROOT / "tools/package-runner.sh", "--linux-only", archive], check=True)
            with tarfile.open(archive) as files:
                names = set(files.getnames())
        for folder in ("CoreGraphics", "UIKit", "frameworks"):
            files = [str(path.relative_to(ROOT)) for path in (ROOT / "swift-host" / folder).rglob("*.swift")]
            self.assertTrue(files)
            self.assertLessEqual(set(files), names)

    def test_an_explicit_button_type_keeps_its_place(self):
        self.assertEqual(rewrite("a; Button<Text>(x) { }"), "a; Button      (x) { }")
        self.assertEqual(rewrite("let b: Button<Text>"), "let b: Button<Text>")


class Sizes(unittest.TestCase):
    def rects(self, *flags, frame=None, title="Hi"):
        steps = [["own", *flags]] + ([["frame", *frame, ["leading", "top"]]] if frame else [])
        tree = [{"kind": "text", "ordered": True, "title": title, "steps": steps}]
        self.assertEqual(len(list(layout.checked(tree))), 1)
        return layout.positions(tree)[0]["rect"][2:]

    def test_a_view_grows_and_shrinks_only_where_it_may(self):
        own = self.rects(False, False, False, False, True)
        self.assertEqual(self.rects(True, True, False, False, True, frame=(200, 90)), [200, 90])
        self.assertEqual(self.rects(True, False, False, False, True, frame=(200, 90)), [200, own[1]])
        self.assertEqual(self.rects(False, False, False, False, True, frame=(5, 90)), own)
        self.assertEqual(self.rects(False, False, True, True, True, frame=(5, 5)), [5, 5])
        long = "A line of text that is much wider than the frame"
        self.assertLess(self.rects(True, False, True, False, True, frame=(100, 90), title=long)[0], 101)
        self.assertGreater(self.rects(True, False, True, False, True, frame=(100, 90), title=long)[1], own[1])

    def test_damaged_steps_are_refused(self):
        for step in (["own"], ["own", True, True, True, True], ["own", 1, 0, 1, 0, 1], ["own", True, True, True, True, "x"]):
            with self.subTest(step), self.assertRaises(ValueError):
                list(layout.checked([{"kind": "text", "title": "x", "steps": [step]}]))


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class Views(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)
        cls.env = dict(os.environ, XDG_CACHE_HOME=str(cls.base / "cache"))

    def run_app(self, source, steps, status=0):
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "Root.swift").write_text(source)
        (work / "checks.json").write_text(json.dumps({"check": steps}))
        result = subprocess.run([ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "checks.json", "--output", "out"],
                                cwd=work, env=self.env, capture_output=True, text=True, timeout=180, check=False)
        self.assertEqual(result.returncode, status, result.stdout + result.stderr)
        self.output, self.host = result.stdout, work / "out/swift-host"
        return json.loads((self.host / "0001/trace.json").read_text())

    def places(self, frame):
        """Where the named elements are in an iPhone's window."""
        return {found.get("label") or found["title"]: found["rect"] for found in layout.positions(frame["tree"])}

    def near(self, rect, expected):
        for a, b in zip(rect, expected, strict=True):
            self.assertAlmostEqual(a, b, delta=1, msg=f"{rect} {expected}")

    def test_calls_come_in_apples_order(self):
        """The lines and frames come from the UIKitView recording in swiftui-reference."""
        self.run_app("""import SwiftUI
import UIKit
struct Field: UIViewRepresentable {
    let text: String
    final class Coordinator { init() { print("Coordinator.init") }; deinit { print("Coordinator.deinit") } }
    func makeCoordinator() -> Coordinator { print("makeCoordinator"); return Coordinator() }
    func makeUIView(context: Context) -> UILabel { print("make \\(text), \\(context.environment.isEnabled)"); return UILabel() }
    func updateUIView(_ view: UILabel, context: Context) {
        print("update \\(view.text ?? "nil") to \\(text), \\(context.environment.isEnabled)")
        view.text = text
    }
    static func dismantleUIView(_ view: UILabel, coordinator: Coordinator) { print("dismantle \\(view.text ?? "nil")") }
}
struct Root: View {
    @State private var text = "one"
    @State private var unrelated = 0
    @State private var disabled = false
    @State private var shown = true
    var body: some View { VStack {
        Button("Text") { print("- text"); text += "+" }
        Button("Unrelated") { print("- unrelated"); unrelated += 1 }
        Button("Disable") { print("- disable"); disabled = true }
        Button("Show or hide") { print("- show or hide"); shown.toggle() }
        Text("Unrelated \\(unrelated)")
        if shown { Field(text: text).disabled(disabled).fixedSize() }
    } }
}""", [["tap", "Text"], ["expect", "one+"], ["tap", "Unrelated"], ["tap", "Disable"], ["tap", "Show or hide"], ["absent", "one+"], ["tap", "Show or hide"]])
        lines = (self.host / "0001/app.log").read_text().splitlines()
        self.assertEqual(lines, """makeCoordinator
Coordinator.init
make one, true
update nil to one, true
- text
update one to one+, true
- unrelated
- disable
update one+ to one+, false
- show or hide
update one+ to one+, false
dismantle one+
Coordinator.deinit
- show or hide
makeCoordinator
Coordinator.init
make one+, false
update nil to one+, false""".splitlines())

    def test_controllers_load_appear_and_go_in_apples_order(self):
        """The lines come from the UIKitControllers recording in swiftui-reference."""
        trace = self.run_app("""import SwiftUI
import UIKit
final class Page: UIViewController {
    override func viewDidLoad() { super.viewDidLoad(); print("viewDidLoad") }
    override func viewWillAppear(_ animated: Bool) { super.viewWillAppear(animated); print("viewWillAppear") }
    override func viewDidAppear(_ animated: Bool) { super.viewDidAppear(animated); print("viewDidAppear") }
    override func viewWillDisappear(_ animated: Bool) { super.viewWillDisappear(animated); print("viewWillDisappear") }
    override func viewDidDisappear(_ animated: Bool) { super.viewDidDisappear(animated); print("viewDidDisappear") }
}
struct Wrapped: UIViewControllerRepresentable {
    let count: Int
    func makeCoordinator() -> Int { print("coordinator"); return 1 }
    func makeUIViewController(context: Context) -> Page { print("make"); return Page() }
    func updateUIViewController(_ page: Page, context: Context) { print("update \\(count)") }
    static func dismantleUIViewController(_ page: Page, coordinator: Int) { print("dismantle") }
}
struct Counter: View { @State private var taps = 0; let count: Int; var body: some View { Button("hosted \\(count) \\(taps)") { taps += 1 } } }
struct Hosted: UIViewControllerRepresentable {
    let count: Int
    func makeUIViewController(context: Context) -> UIHostingController<Counter> { UIHostingController(rootView: Counter(count: count)) }
    func updateUIViewController(_ host: UIHostingController<Counter>, context: Context) { host.rootView = Counter(count: count) }
}
struct Root: View {
    @State private var count = 0
    @State private var shown = true
    var body: some View { VStack {
        if shown { Wrapped(count: count).frame(height: 40) }
        Hosted(count: count).frame(height: 60)
        Button("Add") { count += 1 }
        Button("Toggle") { shown.toggle() }
    } }
}""", [["tap", "hosted 0 0"], ["tap", "Add"], ["expect", "hosted 1 1"], ["tap", "Toggle"]])
        self.assertEqual((self.host / "0001/app.log").read_text().split("\n")[:-1], [
            "coordinator", "make", "viewDidLoad", "update 0", "viewWillAppear", "viewDidAppear", "update 1",
            "update 1", "dismantle", "viewWillDisappear", "viewDidDisappear"])
        left, _, width, _ = self.places(trace["frames"][0])["hosted 0 0"]
        self.assertAlmostEqual(left + width / 2, 201, delta=1)

    def test_text_is_typed_and_reaches_the_delegates(self):
        trace = self.run_app("""import SwiftUI
import UIKit
struct Entry: UIViewRepresentable {
    @Binding var text: String
    final class Coordinator: NSObject, UITextFieldDelegate {
        let parent: Entry
        init(_ parent: Entry) { self.parent = parent }
        func textFieldDidBeginEditing(_ field: UITextField) { print("begin") }
        func textField(_ field: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool { string != "refused" }
        func textFieldDidChangeSelection(_ field: UITextField) { parent.text = field.text ?? "" }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> UITextField { let field = UITextField(); field.placeholder = "Entry"; field.delegate = context.coordinator; return field }
    func updateUIView(_ field: UITextField, context: Context) { field.text = text }
}
struct Notes: UIViewRepresentable {
    @Binding var text: String
    final class Coordinator: NSObject, UITextViewDelegate {
        @Binding var text: String
        init(text: Binding<String>) { _text = text }
        func textViewDidChange(_ view: UITextView) { text = view.text }
    }
    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }
    func makeUIView(context: Context) -> UITextView { let view = UITextView(); view.accessibilityLabel = "Notes"; view.delegate = context.coordinator; return view }
    func updateUIView(_ view: UITextView, context: Context) { view.text = text }
}
struct Search: UIViewRepresentable {
    @Binding var text: String
    final class Coordinator: NSObject, UISearchBarDelegate {
        @Binding var text: String
        init(text: Binding<String>) { _text = text }
        func searchBar(_ bar: UISearchBar, textDidChange text: String) { self.text = text }
    }
    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }
    func makeUIView(context: UIViewRepresentableContext<Search>) -> UISearchBar { let bar = UISearchBar(); bar.placeholder = "Find"; bar.delegate = context.coordinator; return bar }
    func updateUIView(_ bar: UISearchBar, context: UIViewRepresentableContext<Search>) { bar.text = text }
}
struct Root: View {
    @State private var text = "abc"
    @State private var notes = ""
    @State private var query = ""
    var body: some View { VStack {
        Entry(text: $text)
        Text("Typed \\(text)")
        Notes(text: $notes).frame(height: 80)
        Search(text: $query)
        Text("\\(notes.count) letters, \\(query)")
        Button("Set") { text = "from SwiftUI" }
    } }
}""", [["expect", "Typed abc"], ["enter", "Entry", "typed"], ["expect", "Typed typed"], ["enter", "Entry", "refused"], ["expect", "Typed typed"],
        ["tap", "Set"], ["expect", "from SwiftUI"], ["enter", "Notes", "four"], ["enter", "Find", "cats"], ["expect", "4 letters, cats"]])
        self.assertEqual((self.host / "0001/app.log").read_text(), "begin\n")
        entry = self.places(trace["frames"][0])["Entry"]
        self.assertEqual((entry[0], entry[2]), (0, 402))
        self.assertGreater(entry[3], 300)

    def test_views_are_placed_by_frames_constraints_and_stacks(self):
        trace = self.run_app(SHOW + """
func label(_ text: String) -> UILabel { let label = UILabel(); label.text = text; return label }
func card() -> UIView {
    let card = UIView()
    card.backgroundColor = .systemYellow
    card.layer.cornerRadius = 16
    let (pinned, corner, framed) = (label("Pinned"), label("Corner"), label("Framed"))
    for view in [pinned, corner] { view.translatesAutoresizingMaskIntoConstraints = false; card.addSubview(view) }
    framed.frame = CGRect(x: 12, y: 60, width: 90, height: 30)
    card.addSubview(framed)
    NSLayoutConstraint.activate([
        pinned.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 20), card.trailingAnchor.constraint(equalTo: pinned.trailingAnchor, constant: 20),
        pinned.topAnchor.constraint(equalTo: card.topAnchor, constant: 10), pinned.heightAnchor.constraint(equalToConstant: 30),
        corner.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -8), corner.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -8),
    ])
    return card
}
func stack() -> UIView {
    let (first, button) = (label("First"), UIButton(type: .system))
    button.setTitle("Rename", for: .normal)
    button.addAction(UIAction { _ in first.text = "Changed" }, for: .touchUpInside)
    let stack = UIStackView(arrangedSubviews: [first, button])
    (stack.axis, stack.alignment, stack.spacing) = (.vertical, .leading, 4)
    return stack
}
struct Root: View { var body: some View { VStack(spacing: 0) { Show(make: card).frame(width: 300, height: 120); Show(make: stack).frame(width: 300, height: 200) } } }
""", [["expect", "Pinned"], ["tap", "Rename"], ["expect", "Changed"]])
        found = self.places(trace["frames"][0])
        left, top = 51, found["Pinned"][1] - 10
        self.near(found["Pinned"], [left + 20, top + 10, 260, 30])
        self.near(found["Framed"], [left + 12, top + 60, 90, 30])
        self.assertAlmostEqual(found["Corner"][0] + found["Corner"][2], left + 292, delta=1)
        self.assertAlmostEqual(found["Corner"][1] + found["Corner"][3], top + 112, delta=1)
        self.assertAlmostEqual(found["Rename"][0], found["First"][0], delta=1)
        self.assertNotIn("Not real", self.output)

    def test_margins_hold_views_and_a_sheet_keeps_its_settings(self):
        trace = self.run_app(SHOW + """
final class Card: UIView {
    let inside = UILabel()
    override init(frame: CGRect) {
        super.init(frame: frame)
        inside.text = "Inside"
        inside.translatesAutoresizingMaskIntoConstraints = false
        layoutMargins = UIEdgeInsets(top: 10, left: 20, bottom: 30, right: 40)
        addSubview(inside)
        let guide = layoutMarginsGuide
        NSLayoutConstraint.activate([inside.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 5), guide.trailingAnchor.constraint(equalTo: inside.trailingAnchor),
                                     inside.topAnchor.constraint(equalTo: guide.topAnchor), inside.bottomAnchor.constraint(equalTo: guide.bottomAnchor)])
    }
    required init?(coder: NSCoder) { nil }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { super.touchesBegan(touches, with: event) }
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if presses.first?.key?.keyCode == .keyboardSpacebar { return }
        super.pressesBegan(presses, with: event)
    }
}
final class Page: UIViewController, UIAdaptivePresentationControllerDelegate {
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: { _ in }, completion: nil)
    }
    func presentationControllerShouldDismiss(_ controller: UIPresentationController) -> Bool { false }
}
@MainActor func settings() -> String {
    let page = Page()
    page.presentationController?.delegate = page
    page.sheetPresentationController?.detents = [.medium(), .custom { _ in 120 }]
    page.sheetPresentationController?.prefersGrabberVisible = true
    let sheet = page.presentationController as? UISheetPresentationController
    let kept = "\\(sheet?.detents.count ?? 0) \\(sheet?.detents.first?.identifier == .medium) \\(sheet?.prefersGrabberVisible ?? false) \\(sheet?.delegate === page)"
    page.modalPresentationStyle = .fullScreen
    return "\\(kept) \\(page.sheetPresentationController == nil) \\(UIKeyboardHIDUsage.keyboardSpacebar.rawValue) \\(UIKeyboardHIDUsage.keyboardUpArrow.rawValue)"
}
struct Root: View { var body: some View { VStack(spacing: 0) { Text(settings()); Show { Card() }.frame(width: 300, height: 120) } } }
""", [["expect", "2 true true true true 44 82"], ["expect", "Inside"]])
        found = self.places(trace["frames"][0])["Inside"]
        self.near([found[0], found[2], found[3]], [51 + 25, 235, 80])
        self.assertNotIn("Not real", self.output)

    def test_layers_draw_paths_and_transforms_and_end_their_animations(self):
        trace = self.run_app(SHOW + """import QuartzCore
final class Ring: UIView {
    let ring = CAShapeLayer()
    override init(frame: CGRect) {
        super.init(frame: frame)
        ring.path = UIBezierPath(arcCenter: CGPoint(x: 50, y: 50), radius: 40, startAngle: 0, endAngle: 2 * .pi, clockwise: true).cgPath
        ring.fillColor = nil
        ring.strokeColor = UIColor.red.cgColor
        (ring.lineWidth, ring.lineCap, ring.strokeEnd) = (6, .round, 0.75)
        layer.addSublayer(ring)
        let cut = CAShapeLayer()
        cut.path = CGPath(rect: CGRect(x: 0, y: 0, width: 100, height: 60), transform: nil)
        layer.mask = cut
    }
    required init?(coder: NSCoder) { nil }
}
final class Late: UIView {
    let label = UILabel()
    override init(frame: CGRect) {
        super.init(frame: frame)
        label.text = "Late"
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
    }
    required init?(coder: NSCoder) { nil }
    override func updateConstraints() {
        super.updateConstraints()
        NSLayoutConstraint.activate([label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 30), label.topAnchor.constraint(equalTo: topAnchor, constant: 5)])
    }
}
func turned() -> UIView {
    let label = UILabel()
    label.text = "Big"
    label.frame = CGRect(x: 40, y: 40, width: 60, height: 20)
    label.transform = CGAffineTransform(scaleX: 2, y: 2).translatedBy(x: 10, y: 0)
    let parent = UIView()
    parent.addSubview(label)
    return parent
}
@MainActor final class Work: NSObject, ObservableObject, @preconcurrency CAAnimationDelegate {
    @Published var log: [String] = []
    @Published var ticks = 0
    private var link: CADisplayLink?
    let layer = CALayer()
    func go() {
        CATransaction.begin()
        CATransaction.setCompletionBlock { MainActor.assumeIsolated { self.log.append("all over") } }
        let fade = CABasicAnimation(keyPath: "opacity")
        (fade.fromValue, fade.toValue, fade.duration, fade.delegate) = (0, 1, 0.05, self)
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(fade, forKey: "fade")
        log.append("\\(layer.animationKeys() ?? []) \\((layer.animation(forKey: "fade") as? CABasicAnimation)?.keyPath ?? "none")")
        CATransaction.commit()
        link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link?.add(to: .main, forMode: .common)
    }
    @objc func tick(_ link: CADisplayLink) {
        ticks += 1
        if ticks == 5 { link.invalidate() }
    }
    func animationDidStop(_ animation: CAAnimation, finished: Bool) { log.append("stopped \\(finished) \\(layer.animationKeys() == nil)") }
}
func numbers() -> String {
    let turn = CATransform3DRotate(CATransform3DMakeTranslation(10, 20, 0), .pi / 2, 0, 0, 1)
    let back = CATransform3DGetAffineTransform(CATransform3DConcat(turn, CATransform3DInvert(turn)))
    let point = CGPoint(x: 1, y: 0).applying(CATransform3DGetAffineTransform(turn))
    return "\\(Int(point.x.rounded())) \\(Int(point.y.rounded())) \\(CATransform3DIsAffine(turn)) \\(Int(back.a.rounded())) \\(Int(back.tx.rounded()))"
}
struct Root: View {
    @StateObject private var work = Work()
    var body: some View { VStack(spacing: 0) {
        Show { Ring() }.frame(width: 100, height: 100)
        Show(make: turned).frame(width: 300, height: 100)
        Show { Late() }.frame(width: 300, height: 40)
        Button("Go") { work.go() }
        Text(work.log.joined(separator: ", "))
        Text("\\(work.ticks) ticks")
        Text(numbers())
    } }
}
""", [["expect", "10 21 true 1 0"], ["tap", "Go"], ["eventually", "5 ticks", "5000"], ["eventually", '["fade"] opacity, stopped true true, all over', "5000"]])
        found = self.places(trace["frames"][0])
        self.near(found["Big"][2:], [120, 40])
        # The label's middle is at 70, 50, and the offset is doubled too.
        self.assertAlmostEqual(found["Big"][0] + 60, 51 + 70 + 20, delta=1)
        self.assertAlmostEqual(found["Late"][0], 51 + 30, delta=1)
        shown = json.dumps(trace["frames"][0])
        self.assertIn('"mask"', shown)
        self.assertIn("CALayer.add(_:forKey:)", self.output)

    def test_a_view_without_a_size_of_its_own_is_ideally_empty(self):
        """As in the UIViewLayouts recording of swiftui-reference. A size that the view names still counts."""
        trace = self.run_app(SHOW + """
final class Sized: UIView { override var intrinsicContentSize: CGSize { CGSize(width: 120, height: 44) } }
struct Root: View { var body: some View { VStack(spacing: 10) {
    Text("Above")
    Show { UIView() }.fixedSize()
    Text("Between")
    Show { Sized() }.fixedSize()
    Text("Below")
    Show { UIView() }.frame(width: 80, height: 30)
    Text("Last")
} } }
""", [["expect", "Last"]])
        found = self.places(trace["frames"][0])
        gaps = [found[below][1] - found[above][1] - found[above][3] for above, below in (("Above", "Between"), ("Between", "Below"), ("Below", "Last"))]
        self.near(gaps, [20, 64, 50])

    def test_what_is_only_partly_done_is_reported(self):
        self.run_app(SHOW + """
final class Halves: UIView {
    let left = UIView()
    override init(frame: CGRect) { super.init(frame: frame); addSubview(left) }
    required init?(coder: NSCoder) { nil }
    override func layoutSubviews() { left.frame = CGRect(x: 0, y: 0, width: bounds.width / 2, height: bounds.height) }
}
final class Whole: UIView {
    let inner = UIView()
    override init(frame: CGRect) { super.init(frame: frame); addSubview(inner) }
    required init?(coder: NSCoder) { nil }
    override func layoutSubviews() { inner.frame = bounds }
}
struct Root: View { var body: some View { VStack { Text("ready"); Show { Halves() }; Show { Whole() } } } }
""", [["expect", "ready"]])
        self.assertIn("Not real: Halves.layoutSubviews: it was told that the view has the size of the screen", self.output)
        self.assertNotIn("Whole", self.output)

    def test_system_screens_are_named_and_close(self):
        self.run_app("""import SwiftUI
import SafariServices
struct Page: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: URL(string: "https://a.example/x")!) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
struct Share: UIViewControllerRepresentable {
    @Environment(\\.presentationMode) var mode
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: ["Hello", URL(string: "https://b.example")!], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, done, _, _ in print("done \\(done)"); mode.wrappedValue.dismiss() }
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
struct Pick: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> some UIViewController { UIImagePickerController() }
    func updateUIViewController(_ controller: UIViewControllerType, context: Context) {}
}
struct Root: View {
    @State private var page = false
    @State private var share = false
    @State private var pick = false
    let missing: String? = nil
    var body: some View { VStack {
        Button("Page") { page = true }.sheet(isPresented: $page) { Page() }
        Button("Share it") { share = true }.sheet(isPresented: $share) { Share() }
        Button("Pick") { pick = true }.sheet(isPresented: $pick) { Pick() }
        missing.map(Text.init)
        Optional("given").map { Text($0) }
    } }
}""", [["expect", "given"], ["tap", "Page"], ["expect", "https://a.example/x"], ["tap", "Done"], ["absent", "https://a.example/x"],
        ["tap", "Share it"], ["did", "share", "Hello, https://b.example"], ["tap", "Close"], ["absent", "Close"], ["tap", "Pick"], ["tap", "Cancel"], ["absent", "Cancel"]])
        self.assertEqual((self.host / "0001/app.log").read_text().splitlines()[0], "done false")
        for line in ("SFSafariViewController: a placeholder names the page, which is not loaded", "UIActivityViewController: a placeholder names what is shared",
                     "UIImagePickerController: there are no photos and no camera"):
            self.assertIn("Not real: " + line, self.output)
        self.assertEqual(len(json.loads((self.host / "report.json").read_text())["reached"]), 3)

    def test_classes_with_their_own_init_can_use_their_parts(self):
        """Every responder is on the main actor, so a subclass's `init()` is too."""
        trace = self.run_app(SHOW + """final class Card: UIView {
    let title = UILabel()
    let inner = UIView()
    init() {
        super.init(frame: .zero)
        inner.frame = CGRect(x: 0, y: 0, width: 100, height: 20)
        title.frame = inner.frame
        title.text = "In a view"
        inner.addSubview(title)
        addSubview(inner)
    }
    required init?(coder: NSCoder) { fatalError() }
}
final class Page: UIViewController {
    let label = UILabel()
    init() { super.init(nibName: nil, bundle: nil); label.text = "In a controller"; label.frame = CGRect(x: 0, y: 0, width: 140, height: 20) }
    required init?(coder: NSCoder) { fatalError() }
    override func viewDidLoad() { super.viewDidLoad(); view.addSubview(label) }
}
final class Delegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    let card: Card
    override init() { card = Card(); super.init(); card.isHidden = false }
}
struct ShowPage: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Page { Page() }
    func updateUIViewController(_ page: Page, context: Context) {}
}
struct Root: View {
    var body: some View { VStack {
        Show { Card() }.frame(width: 100, height: 20)
        ShowPage().frame(width: 140, height: 20)
        Text(Delegate().card.title.text ?? "none")
    } }
}""", [["expect", "In a controller"]])
        self.assertLessEqual({"In a view", "In a controller"}, set(self.places(trace["frames"][0])))

    def test_a_page_controller_turns_its_pages(self):
        source = """import SwiftUI
import UIKit
struct Leaf: View {
    let name: String
    @State private var count = 0
    var body: some View { VStack { Text("\\(name) \\(count)"); Button("Add") { count += 1 } } }
}
struct Pager: UIViewControllerRepresentable {
    let pages: [UIViewController]
    let counts: Bool
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIViewController(context: Context) -> UIPageViewController {
        let pager = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal)
        pager.dataSource = counts ? context.coordinator.dotted : context.coordinator
        pager.delegate = context.coordinator
        pager.setViewControllers([pages[0]], direction: .forward, animated: true)
        return pager
    }
    func updateUIViewController(_ pager: UIPageViewController, context: Context) {}
    class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        let parent: Pager
        lazy var dotted = Dotted(self)
        init(_ parent: Pager) { self.parent = parent }
        func pageViewController(_ pager: UIPageViewController, viewControllerBefore page: UIViewController) -> UIViewController? {
            let index = parent.pages.firstIndex(of: page)!
            return index == 0 ? nil : parent.pages[index - 1]
        }
        func pageViewController(_ pager: UIPageViewController, viewControllerAfter page: UIViewController) -> UIViewController? {
            parent.pages[(parent.pages.firstIndex(of: page)! + 1) % parent.pages.count]
        }
        func pageViewController(_ pager: UIPageViewController, didFinishAnimating finished: Bool, previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
            print("turned from \\(parent.pages.firstIndex(of: previousViewControllers[0])!) to \\(parent.pages.firstIndex(of: pager.viewControllers![0])!)")
        }
    }
    class Dotted: NSObject, UIPageViewControllerDataSource {
        let base: Coordinator
        init(_ base: Coordinator) { self.base = base }
        func pageViewController(_ pager: UIPageViewController, viewControllerBefore page: UIViewController) -> UIViewController? { base.pageViewController(pager, viewControllerBefore: page) }
        func pageViewController(_ pager: UIPageViewController, viewControllerAfter page: UIViewController) -> UIViewController? { base.pageViewController(pager, viewControllerAfter: page) }
        func presentationCount(for pager: UIPageViewController) -> Int { base.parent.pages.count }
        func presentationIndex(for pager: UIPageViewController) -> Int { 0 }
    }
}
struct Root: View {
    let plain = ["one", "two", "three"].map { UIHostingController(rootView: Leaf(name: $0)) }
    let dotted = ["a", "b"].map { UIHostingController(rootView: Leaf(name: $0)) }
    @State private var counts = false
    var body: some View {
        VStack {
            Button("Dots") { counts = true }
            if counts { Pager(pages: dotted, counts: true) } else { Pager(pages: plain, counts: false) }
        }
    }
}
"""
        self.run_app(source, [
            ["tap", "Add"], ["expect", "one 1"], ["absent", "two 0"], ["swipe", "one 1", "right"], ["expect", "one 1"],
            ["swipe", "one 1", "left"], ["expect", "two 0"], ["absent", "one 1"], ["swipe", "two 0", "left"], ["swipe", "three 0", "left"],
            ["expect", "one 1"], ["tap", "Dots"], ["value", "page dots", "1 of 2"], ["swipe", "a 0", "left"], ["value", "page dots", "2 of 2"]])
        lines = (self.host / "0001/app.log").read_text().splitlines()
        self.assertEqual([line for line in lines if line.startswith("turned")], [
            "turned from 0 to 1", "turned from 1 to 2", "turned from 2 to 0", "turned from 0 to 1"])

    def test_a_page_controller_calls_like_apples(self):
        # The lines are from PageControllers in swiftui-reference, without the pages' onAppear, which comes later here.
        source = """import SwiftUI
import UIKit
final class Page: UIHostingController<Text> {
    let name: String
    init(_ name: String) { self.name = name; super.init(rootView: Text("page \\(name)")) }
    required init?(coder: NSCoder) { nil }
    override func viewDidLoad() { super.viewDidLoad(); print("\\(name) loaded") }
    override func viewWillAppear(_ animated: Bool) { super.viewWillAppear(animated); print("\\(name) will appear \\(animated)") }
    override func viewDidAppear(_ animated: Bool) { super.viewDidAppear(animated); print("\\(name) did appear \\(animated)") }
    override func viewWillDisappear(_ animated: Bool) { super.viewWillDisappear(animated); print("\\(name) will disappear \\(animated)") }
    override func viewDidDisappear(_ animated: Bool) { super.viewDidDisappear(animated); print("\\(name) did disappear \\(animated)") }
}
struct Pager: UIViewControllerRepresentable {
    let pages: [Page]
    @Binding var shown: Int
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIViewController(context: Context) -> UIPageViewController {
        let pager = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal)
        pager.dataSource = context.coordinator
        pager.delegate = context.coordinator
        return pager
    }
    func updateUIViewController(_ pager: UIPageViewController, context: Context) {
        context.coordinator.parent = self
        guard pager.viewControllers?.first !== pages[shown] else { return }
        pager.setViewControllers([pages[shown]], direction: .forward, animated: false) { print("set \\($0)") }
    }
    class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        var parent: Pager
        init(_ parent: Pager) { self.parent = parent }
        private func page(_ controller: UIViewController, _ step: Int) -> UIViewController? {
            let index = parent.pages.firstIndex(of: controller as! Page)! + step
            return parent.pages.indices.contains(index) ? parent.pages[index] : nil
        }
        func pageViewController(_ pager: UIPageViewController, viewControllerBefore controller: UIViewController) -> UIViewController? {
            print("before \\((controller as! Page).name)")
            return page(controller, -1)
        }
        func pageViewController(_ pager: UIPageViewController, viewControllerAfter controller: UIViewController) -> UIViewController? {
            print("after \\((controller as! Page).name)")
            return page(controller, 1)
        }
        func pageViewController(_ pager: UIPageViewController, willTransitionTo pending: [UIViewController]) { print("will turn to \\((pending[0] as! Page).name)") }
        func pageViewController(_ pager: UIPageViewController, didFinishAnimating finished: Bool, previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
            print("turned from \\((previousViewControllers[0] as! Page).name)")
            parent.shown = parent.pages.firstIndex(of: pager.viewControllers!.first as! Page)!
        }
    }
}
struct Root: View {
    @State private var shown = 0
    @State private var pages = ["one", "two", "three"].map { Page($0) }
    var body: some View { VStack { Text("Shown \\(shown)"); Button("First") { print("tap"); shown = 0 }; Pager(pages: pages, shown: $shown) } }
}
"""
        def turn(old, new):
            return [f"will turn to {new}", f"{new} will appear true", f"{old} will disappear true", f"{new} did appear true", f"{old} did disappear true", f"turned from {old}"]

        self.run_app(source, [
            ["swipe", "page one", "left"], ["expect", "Shown 1"], ["swipe", "page two", "left"], ["expect", "Shown 2"], ["swipe", "page three", "left"],
            ["swipe", "page three", "right"], ["expect", "Shown 1"], ["tap", "First"], ["expect", "page one"], ["swipe", "page one", "left"], ["expect", "Shown 1"]])
        self.assertEqual((self.host / "0001/app.log").read_text().splitlines(), [
            "one loaded", "set true", "one will appear false", "one did appear false",
            "after one", "two loaded", "before one", *turn("one", "two"), "after two", "three loaded",
            *turn("two", "three"), "after three",
            *turn("three", "two"), "before two",
            "tap", "one will appear false", "two will disappear false", "two did disappear false", "one did appear false", "set true",
            "after one", "before one", *turn("one", "two"), "after two"])

    def test_hot_edits_of_uikit_code_rebuild(self):
        source = """import SwiftUI
import UIKit
@main struct Hot: App { var body: some Scene { WindowGroup { Root() } } }
struct Name: UIViewRepresentable {
    func makeUIView(context: Context) -> UILabel { let label = UILabel(); label.text = "old"; return label }
    func updateUIView(_ view: UILabel, context: Context) {}
}
struct Root: View {
    @State private var count = 0
    var body: some View { VStack { Name().fixedSize(); Button("Add") { count += 1 }; Text("Count \\(count)") } }
}
"""
        path = Path(tempfile.mkdtemp(dir=self.base)) / "Hot.swift"
        path.write_text(source)
        process = subprocess.Popen([ROOT / "vphone", "swift", "explore", "--live", "--hot", path], env=self.env, text=True,
                                   stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.addCleanup(lambda: (process.kill(), process.communicate()))

        def send(*step):
            process.stdin.write(json.dumps(step) + "\n")
            process.stdin.flush()
            return json.loads(process.stdout.readline())

        process.stdout.readline()
        send("tap", "Add")
        path.write_text(source.replace('"old"', '"new"'))
        reply = send("reload")
        self.assertNotEqual(reply["reload"], "patched", reply)
        self.assertIn("new", json.dumps(reply["items"]))
        self.assertNotIn("old", json.dumps(reply["items"]))
        process.communicate(timeout=60)


if __name__ == "__main__":
    unittest.main()
