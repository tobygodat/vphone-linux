"""Check apps that start through UIKit: an app delegate, a scene delegate and a window with a UIHostingController."""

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
    from support import rewrite

VIEW = """
struct Start: View {
    @State private var count = 0
    @State private var name = ""
    @FocusState private var focused: Bool
    var body: some View { VStack {
        Text("Count \\(count)").onAppear { print("onAppear") }
        Button("Add") { count += 1 }
        TextField("Name", text: $name).focused($focused)
        Button("Focus") { focused = true }
        Text(focused ? "focused" : "not focused")
        Button("Send action") {
            print("handled", UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil))
        }
        Button("End editing") {
            let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene
            print("ended", scene?.windows.first?.endEditing(true) as Any)
        }
    }.onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in print("view heard didBecomeActive") } }
}
"""
DELEGATE = """import UIKit
import SwiftUI
@UIApplicationMain
class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        print("didFinishLaunching", application.delegate === self, application === UIApplication.shared)
        return true
    }
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        print("configurationForConnecting", session.role == .windowApplication)
        return UISceneConfiguration(name: "Default Configuration", sessionRole: session.role)
    }
    func applicationDidBecomeActive(_ application: UIApplication) { print("applicationDidBecomeActive") }
}
"""
SCENE = """
class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    let made = ["scene", "delegate"].joined(separator: " ")
    override init() { super.init(); print("init", made) }
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        print("willConnectTo")
        if let windowScene = scene as? UIWindowScene {
            let window = UIWindow(windowScene: windowScene)
            window.rootViewController = UIHostingController(rootView: Start())
            self.window = window
            window.makeKeyAndVisible()
            print("visible", window.isKeyWindow, window.frame.width, window.frame.height)
        }
    }
    func sceneWillEnterForeground(_ scene: UIScene) { print("sceneWillEnterForeground") }
    func sceneDidBecomeActive(_ scene: UIScene) { print("sceneDidBecomeActive") }
}
"""


class Rewrite(unittest.TestCase):
    def test_changes_only_what_linux_cannot_compile_and_keeps_positions(self):
        text = """import UIKit.UIImage
// @UIApplicationMain in a comment
@UIApplicationMain class A {
    @objc func b() {}
    @objc(cc:) func c() {}
    let d = "@UIApplicationMain #selector(UIResponder.resignFirstResponder)"
    let e = #selector(UIResponder.resignFirstResponder), f = #selector(b)
    let g = #selector(self.b), h = #selector(A.b(_:)), i = #selector(getter: j)
}
"""
        new = rewrite(text)
        self.assertEqual([len(line) for line in new.split("\n")], [len(line) for line in text.split("\n")])
        lines = new.split("\n")
        self.assertEqual(lines[0].rstrip(), "import UIKit")
        self.assertEqual(lines[1], text.split("\n")[1])
        self.assertTrue(lines[2].startswith("@main "))
        self.assertNotIn("@objc", new)
        self.assertEqual(lines[5], text.split("\n")[5])
        self.assertIn('e = "resignFirstResponder"', lines[6])
        self.assertIn("f =   _S(Self.b)", lines[6])
        self.assertIn("g =        _S(Self.b), h = _S(       A.b(_:)), i = #selector(getter: j)", lines[7])
        self.assertEqual(rewrite("struct A {}"), "struct A {}")

    def test_an_app_sees_an_iphone_simulator(self):
        text = """#if os(iOS) || os(macOS) // os(iOS)
let a = "#if os(iOS)", b = os(iOS)
  #elseif !targetEnvironment( simulator ) && os(Linux)
#endif
"""
        new = rewrite(text, phone=True)
        self.assertEqual([len(line) for line in new.split("\n")], [len(line) for line in text.split("\n")])
        self.assertEqual([line.split() for line in new.split("\n")[:3]], [
            ["#if", "true", "||", "os(macOS)", "//", "os(iOS)"], text.split("\n")[1].split(), ["#elseif", "!true", "&&", "false"]])
        self.assertEqual(rewrite(text), text)


SELECTORS = """import SwiftUI
extension Notification.Name { static let ping = Notification.Name("ping"), pong = Notification.Name("pong") }
class Base: NSObject {
    let name: String
    init(_ name: String) {
        self.name = name
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(heard), name: .ping, object: nil)
        center.addObserver(self, selector: #selector(self.old(_:)), name: .ping, object: nil)
        center.addObserver(self, selector: #selector(Base.bare), name: .pong, object: nil)
    }
    @objc private func heard(_ note: Notification) { print(name, "heard", note.name.rawValue, note.object ?? "nothing") }
    @objc func old(_ note: NSNotification) { print(name, "old", note.name.rawValue) }
    @objc func bare() { print(name, "bare") }
    deinit { print(name, "gone") }
}
final class Special: Base { override func bare() { print(name, "special") } }
@MainActor final class Model: ObservableObject {
    @Published var count = 0
    lazy var button: UIButton = {
        let button = UIButton(type: .system)
        button.addTarget(self, action: #selector(pressed(_:)), for: .touchUpInside)
        return button
    }()
    @objc func pressed(_ sender: UIButton) { count += sender === button ? 1 : 100 }
    @objc func ticked(_ timer: Timer) { count += 10; timer.invalidate() }
    func tick() { Timer(timeInterval: 1, target: self, selector: #selector(ticked), userInfo: nil, repeats: true).fire() }
}
@main struct Shown: App { var body: some Scene { WindowGroup { Screen() } } }
struct Screen: View {
    @StateObject private var model = Model()
    @State private var kept: Base? = Special("kept")
    var body: some View {
        VStack {
            Text("Count \\(model.count)")
            Button("Ping") {
                _ = Base("short")
                NotificationCenter.default.post(name: .ping, object: "me")
                NotificationCenter.default.post(name: .pong, object: nil)
            }
            Button("Press") { model.button.sendActions(for: .touchUpInside) }
            Button("Tick") { model.tick() }
            Button("Stop") { NotificationCenter.default.removeObserver(kept!, name: .ping, object: nil) }
            Button("Stop all") { NotificationCenter.default.removeObserver(kept!) }
            Button("Wrong") { UIApplication.shared.sendAction(Selector("save"), to: model, from: nil, for: nil) }
        }
    }
}
"""


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class Start(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)
        cls.env = dict(os.environ, XDG_CACHE_HOME=str(cls.base / "cache"))

    def run_app(self, source, steps, status=0):
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "App.swift").write_text(source)
        (work / "checks.json").write_text(json.dumps({"check": steps}))
        result = subprocess.run([ROOT / "vphone", "swift", "App.swift", "--checks", "checks.json", "--output", "out"],
                                cwd=work, env=self.env, capture_output=True, text=True, timeout=180, check=False)
        self.assertEqual(result.returncode, status, result.stdout + result.stderr)
        self.assertEqual((work / "App.swift").read_text(), source)
        report = json.loads((work / "out/swift-host/report.json").read_text())["results"][0]
        return (work / "out/swift-host/0001/app.log").read_text().splitlines(), report.get("error")

    def test_selectors_call_the_methods_they_name(self):
        log, error = self.run_app(SELECTORS, [
            ["tap", "Ping"], ["tap", "Press"], ["expect", "Count 1"], ["tap", "Tick"], ["expect", "Count 11"],
            ["tap", "Stop"], ["tap", "Ping"], ["tap", "Stop all"], ["tap", "Ping"], ["expect", "Count 11"]])
        self.assertIsNone(error)
        lines = [line for line in log if line.startswith(("kept", "short"))]
        lines[1:3] = sorted(lines[1:3])  # A notification reaches its observers in no fixed order.
        self.assertEqual(lines, [
            "short gone", "kept heard ping me", "kept old ping", "kept special", "short gone", "kept special", "short gone"])
        _, error = self.run_app(SELECTORS, [["tap", "Wrong"], ["expect", "Count 0"]], status=1)
        self.assertIn("Model can't run the selector save", error)

    def test_an_app_with_menus_and_key_commands_starts(self):
        printed, _ = self.run_app("""import SwiftUI
import UIKit
final class Delegate: UIResponder, UIApplicationDelegate {
    @objc func new(_ sender: AnyObject?) {}
    override var keyCommands: [UIKeyCommand]? { [UIKeyCommand(title: "Up", action: #selector(new(_:)), input: UIKeyCommand.inputUpArrow)] }
    override func buildMenu(with builder: UIMenuBuilder) {
        print("built")
        builder.remove(menu: .edit)
        builder.replaceChildren(ofMenu: .file) { old in
            var children = old
            let item = UIKeyCommand(input: "N", modifierFlags: .command, action: #selector(new(_:)))
            item.title = "New"
            children.insert(item, at: 0)
            return children
        }
    }
}
@main struct Shown: App {
    @UIApplicationDelegateAdaptor(Delegate.self) var delegate
    var body: some Scene { WindowGroup { Text(delegate.keyCommands!.map(\\.title).joined()) } }
}
""", [["expect", "Up"]])
        self.assertEqual(printed, [])

    def test_a_scene_delegate_starts_in_apples_order(self):
        """The order is the one in the SceneStart recording, the answers the ones in KeyboardDismissal."""
        printed, _ = self.run_app(DELEGATE + SCENE + VIEW, [
            ["tap", "Add"], ["expect", "Count 1"], ["tap", "Send action"], ["tap", "Focus"], ["expect", "focused"],
            ["tap", "Send action"], ["expect", "not focused"], ["tap", "Focus"], ["tap", "End editing"], ["expect", "not focused"]])
        self.assertEqual(printed, [
            "didFinishLaunching true true", "configurationForConnecting true", "init scene delegate", "willConnectTo", "visible true 402.0 874.0",
            "sceneWillEnterForeground", "onAppear", "sceneDidBecomeActive", "view heard didBecomeActive",
            "handled false", "handled true", "ended Optional(true)"])

    def test_an_app_delegate_can_make_the_window(self):
        source = DELEGATE.replace("        return true\n", """        window = UIWindow(frame: UIScreen.main.bounds)
        window?.rootViewController = UIHostingController(rootView: Start())
        window?.makeKeyAndVisible()
        return true
""", 1).replace("UIApplicationDelegate {\n", "UIApplicationDelegate {\n    var window: UIWindow?\n", 1)
        printed, _ = self.run_app(source + VIEW, [["tap", "Add"], ["expect", "Count 1"]])
        self.assertIn("applicationDidBecomeActive", printed)

    def test_a_swiftui_app_can_have_a_delegate(self):
        """The lines are the ones in the DelegateAdaptor recording."""
        printed, _ = self.run_app("""import SwiftUI
import UIKit
final class Delegate: NSObject, UIApplicationDelegate, ObservableObject {
    @Published var taps = 0
    override init() { super.init(); print("delegate init") }
    func application(_ application: UIApplication, willFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool { print("willFinish"); return true }
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool { print("didFinish"); return true }
}
struct Taps: View {
    @EnvironmentObject var delegate: Delegate
    var body: some View { VStack {
        Text("Taps \\(delegate.taps)").onAppear { print("onAppear") }
        Button("Tap") { delegate.taps += 1 }
        Button("Who") { print("same", UIApplication.shared.delegate === delegate, UIApplication.shared.delegate is Delegate) }
    } }
}
@main struct Adaptor: App {
    @UIApplicationDelegateAdaptor(Delegate.self) var delegate
    init() { print("app init") }
    var body: some Scene { WindowGroup { Taps() } }
}
""", [["tap", "Tap"], ["expect", "Taps 1"], ["tap", "Who"]])
        self.assertEqual(printed, ["delegate init", "app init", "willFinish", "didFinish", "onAppear", "same false false"])

    def test_hot_edits_match_a_fresh_build(self):
        """An edit to a view loads into the running app. One to a delegate rebuilds, because the delegate has already run."""
        work = Path(tempfile.mkdtemp(dir=self.base))
        path = work / "App.swift"
        source = DELEGATE + SCENE + VIEW.replace("#selector(UIResponder.resignFirstResponder)", 'Selector("resignFirstResponder")')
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
        path.write_text(source.replace("Count \\(count)", "Total \\(count)"))
        reply = send("reload")
        self.assertEqual(reply["reload"], "patched", reply)
        self.assertIn("Total 1", json.dumps(reply["items"]))
        path.write_text(source.replace("rootView: Start()", "rootView: VStack { Text(\"Other\"); Start() }"))
        reply = send("reload")
        self.assertIn("Other", json.dumps(reply["items"]), reply)
        self.assertNotIn("Total", json.dumps(reply["items"]))
        process.communicate(timeout=60)

    def test_sheets_and_view_controllers(self):
        view = """
struct Start: View {
    @State private var shown = false
    @State private var note = "none"
    private var root: UIViewController? { UIApplication.shared.windows.first?.rootViewController }
    var body: some View { VStack {
        Button("Open") { UIPasteboard.general.string = "opened"; shown = true }
        Button("Look") { note = root?.presentedViewController == nil ? "nothing" : "something" }
        Text(note)
    }.sheet(isPresented: $shown, onDismiss: { UISelectionFeedbackGenerator().selectionChanged() }) {
        Button("Look inside") { note = root?.presentedViewController == nil ? "nothing" : "something" }
    } }
}
"""
        self.run_app(DELEGATE + SCENE + view, [["tap", "Look"], ["expect", "nothing"], ["tap", "Open"], ["did", "copy", "opened"],
                                              ["tap", "vphone.dismiss"], ["did", "haptic", "selection"], ["tap", "Look"], ["expect", "nothing"]])
        _, error = self.run_app(DELEGATE + SCENE + view, [["tap", "Open"], ["tap", "Look inside"], ["expect", "never"]], status=1)
        self.assertIn("SwiftUI's own sheets", error)

    def test_what_the_host_cannot_show_stops_the_app(self):
        for old, new, message in [
            ("UIHostingController(rootView: Start())", "UIViewController()", "can only show a UIHostingController"),
            ("window.makeKeyAndVisible()", "", "without a visible window"),
        ]:
            with self.subTest(message):
                _, error = self.run_app(DELEGATE + SCENE.replace(old, new) + VIEW, [["expect", "Count 0"]], status=1)
                self.assertIn(message, error)


if __name__ == "__main__":
    unittest.main()
