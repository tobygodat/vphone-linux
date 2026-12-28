"""Check state that reaches past one view: environment, modifiers, bindings, preferences, saved values and tasks."""

import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MODEL = "@MainActor final class Cart: ObservableObject { @Published var count = 0; @Published var gift = false }\n"


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class SwiftState(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)
        cls.env = dict(os.environ, XDG_CACHE_HOME=str(cls.base / "cache"))

    def exercise(self, source, steps, error=None):
        """Run the steps and return what the app printed."""
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "Main.swift").write_text("import SwiftUI\n" + source)
        (work / "check.json").write_text(json.dumps({"check": steps}))
        view = [] if "@main" in source else ["--view", "Root"]
        result = subprocess.run(
            [ROOT / "vphone", "swift", "Main.swift", *view, "--checks", "check.json", "--output", "out"],
            cwd=work, env=self.env, capture_output=True, text=True, timeout=180,
        )
        self.assertEqual(result.returncode, int(error is not None), result.stdout + result.stderr)
        log = (work / "out/swift-host/0001/app.log").read_text()
        if error:
            report = json.loads((work / "out/swift-host/report.json").read_text())["results"][0]["error"]
            self.assertIn(error, report + log)
        return log.splitlines()

    def test_app_model_reaches_every_screen(self):
        self.exercise(MODEL + """
            struct Badge: View {
                @EnvironmentObject private var cart: Cart
                var body: some View { Text("Badge \\(cart.count) \\(cart.gift)"); Toggle("Gift", isOn: $cart.gift) }
            }
            struct Shop: View {
                @EnvironmentObject private var cart: Cart
                var body: some View {
                    NavigationStack {
                        VStack { Button("Add") { cart.count += 1 }; NavigationLink("Open") { Badge() } }
                    }
                }
            }
            @main struct Store: App {
                @StateObject private var cart = Cart()
                @State private var opened = 0
                var body: some Scene { WindowGroup { VStack { Shop(); Text("App \\(cart.count)") }.environmentObject(cart) } }
            }
        """, [["tap", "Add"], ["expect", "App 1"], ["tap", "Open"], ["expect", "Badge 1 false"], ["tap", "Gift"],
              ["expect", "Badge 1 true"], ["value", "Gift", "on"]])

    def test_only_views_that_declare_an_environment_value_run_with_it(self):
        # EnvironmentReads in swiftui-reference.
        steps = [["tap", "Other 0"], ["expect", "Other 1"], ["tap", "Level up"], ["expect", "Level 2"],
                 ["tap", "Sign in"], ["expect", "User Ann"]]
        log = self.exercise("""
            struct LevelKey: EnvironmentKey { static let defaultValue = 0 }
            extension EnvironmentValues { var level: Int { get { self[LevelKey.self] } set { self[LevelKey.self] = newValue } } }
            @MainActor final class Session: ObservableObject { @Published var user = "none" }
            struct Reads: View {
                @Environment(\\.level) private var level
                var body: some View { let _ = print("Reads"); Text("Level \\(level)") }
            }
            struct Ignores: View {
                @Environment(\\.level) private var level
                var body: some View { let _ = print("Ignores"); Text("Ignores") }
            }
            struct User: View {
                @EnvironmentObject private var session: Session
                var body: some View { let _ = print("User"); Text("User \\(session.user)") }
            }
            struct Between: View { var body: some View { let _ = print("Between"); Reads(); Ignores(); User() } }
            struct Root: View {
                @State private var level = 1
                @State private var other = 0
                @StateObject private var session = Session()
                var body: some View {
                    let _ = print("Root")
                    VStack {
                        Between().environment(\\.level, level)
                        Button("Level up") { level += 1 }
                        Button("Other \\(other)") { other += 1 }
                        Button("Sign in") { session.user = "Ann" }
                    }.environmentObject(session)
                }
            }
        """, steps)
        self.assertEqual(log, ["Root", "Between", "Reads", "Ignores", "User", "Root", "Root", "Reads", "Ignores", "Root", "User"])

    def test_skipped_views_still_report(self):
        # Nothing in Writer changes, but its preference has to be there for each new sum, and it appears only once.
        log = self.exercise("""
            struct Sum: PreferenceKey {
                static let defaultValue = 0
                static func reduce(value: inout Int, nextValue: () -> Int) { value += nextValue() }
            }
            struct Writer: View {
                var body: some View {
                    let _ = print("Writer")
                    Text("ten").preference(key: Sum.self, value: 10).onAppear { print("appear") }.task { print("task") }
                }
            }
            struct Root: View {
                @State private var more = 1
                @State private var sum = 0
                var body: some View {
                    VStack {
                        VStack { Writer(); Text("more").preference(key: Sum.self, value: more) }.onPreferenceChange(Sum.self) { sum = $0 }
                        Text("Sum \\(sum)")
                        Button("More") { more += 1 }
                    }
                }
            }
        """, [["expect", "Sum 11"], ["tap", "More"], ["expect", "Sum 12"], ["tap", "More"], ["expect", "Sum 13"]])
        self.assertEqual(log, ["Writer", "appear", "task"])

    def test_modifiers_joined_ahead_of_use_keep_their_state(self):
        self.exercise("""
            struct Counts: ViewModifier {
                let name: String
                @State private var taps = 0
                func body(content: Content) -> some View { content; Button("\\(name) \\(taps)") { taps += 1 } }
            }
            struct Root: View {
                @State private var passes = 0
                var body: some View {
                    VStack {
                        Text("Passes \\(passes)").modifier(Counts(name: "a").concat(Counts(name: "b")))
                        Button("Pass") { passes += 1 }
                    }
                }
            }
        """, [["tap", "a 0"], ["tap", "b 0"], ["tap", "b 1"], ["tap", "Pass"], ["expect", "Passes 1"], ["expect", "a 1"], ["expect", "b 2"]])

    def test_saved_values_follow_code_that_knows_no_views(self):
        # AppStorageDefaults in swiftui-reference.
        self.exercise("""
            struct Reader: View { @AppStorage("score") private var score = 99; var body: some View { Text("Reader \\(score)") } }
            struct Root: View {
                var body: some View {
                    VStack {
                        Reader()
                        Button("Set") { UserDefaults.standard.set(50, forKey: "score") }
                        Button("Remove") { UserDefaults.standard.removeObject(forKey: "score") }
                    }
                }
            }
        """, [["expect", "Reader 99"], ["tap", "Set"], ["expect", "Reader 50"], ["tap", "Remove"], ["expect", "Reader 99"]])

    def test_optional_environment_values_keep_their_defaults(self):
        self.exercise("""
            struct Limit: EnvironmentKey { static let defaultValue: Int? = 3 }
            extension EnvironmentValues { var limit: Int? { get { self[Limit.self] } set { self[Limit.self] = newValue } } }
            struct Reading: View {
                let name: String
                @Environment(\\.horizontalSizeClass) private var width
                @Environment(\\.verticalSizeClass) private var height
                @Environment(\\.limit) private var limit
                var body: some View { Text("\\(name) \\(width == .compact) \\(height == .regular) \\(limit ?? -1)") }
            }
            struct Root: View {
                var body: some View { VStack { Reading(name: "unset"); Reading(name: "nil").environment(\\.limit, nil) } }
            }
        """, [["expect", "unset true true 3"], ["expect", "nil true true -1"]])

    def test_nearest_environment_value_wins(self):
        self.exercise(MODEL + """
            private struct Level: EnvironmentKey { static let defaultValue = 0 }
            extension EnvironmentValues { var level: Int { get { self[Level.self] } set { self[Level.self] = newValue } } }
            @Observable @MainActor final class Notes { var text = "empty" }
            struct Show: View {
                let name: String
                @Environment(\\.level) private var level
                @Environment(\\.isEnabled) private var enabled
                @Environment(\\.colorScheme) private var scheme
                @Environment(Notes.self) private var notes: Notes?
                var body: some View { Text("\\(name) \\(level) \\(enabled) \\(scheme) \\(notes?.text ?? "none")") }
            }
            struct Root: View {
                @State private var level = 1
                @State private var notes = Notes()
                var body: some View {
                    VStack {
                        Show(name: "outer")
                        Show(name: "inner").environment(\\.level, 5).environment(\\.level, 6)
                        Show(name: "more").transformEnvironment(\\.level) { $0 += 10 }.disabled(true)
                        VStack { Show(name: "off").disabled(false) }.disabled(true)
                        Show(name: "dark").environment(\\.colorScheme, .dark).environment(notes)
                        Button("Next") { level += 1; notes.text = "new" }
                    }.environment(\\.level, level)
                }
            }
        """, [["expect", "outer 1 true light none"], ["expect", "inner 5 true light none"], ["expect", "more 11 false light none"],
              ["expect", "off 1 false light none"], ["expect", "dark 1 true dark empty"], ["tap", "Next"],
              ["expect", "outer 2 true light none"], ["expect", "more 12 false light none"], ["expect", "dark 2 true dark new"]])

    def test_missing_environment_object_stops_the_app(self):
        self.exercise(MODEL + """
            struct Root: View { @EnvironmentObject private var cart: Cart; var body: some View { Text("\\(cart.count)") } }
        """, [["expect", "0"]], error="No ObservableObject of type Cart found")

    def test_dismiss_leaves_only_the_pushed_screen(self):
        self.exercise("""
            struct Second: View {
                @Environment(\\.presentationMode) private var mode
                var body: some View { Text("Second \\(mode.wrappedValue.isPresented)"); Button("Close two") { mode.wrappedValue.dismiss() } }
            }
            struct First: View {
                @Environment(\\.dismiss) private var dismiss
                var body: some View { VStack { NavigationLink("Deeper") { Second() }; Button("Close one") { dismiss() } } }
            }
            struct Root: View {
                @Environment(\\.isPresented) private var presented
                @Environment(\\.dismiss) private var dismiss
                var body: some View {
                    NavigationStack { VStack { Text("Home \\(presented)"); NavigationLink("Open") { First() }; Button("Nothing") { dismiss() } } }
                }
            }
        """, [["tap", "Nothing"], ["expect", "Home false"], ["tap", "Open"], ["tap", "Deeper"], ["expect", "Second true"],
              ["tap", "Close two"], ["expect", "Deeper"], ["tap", "Close one"], ["expect", "Home false"]])

    def test_modifier_keeps_its_own_state_and_its_content(self):
        self.exercise("""
            struct Counted: ViewModifier {
                let name: String
                @State private var count = 0
                func body(content: Content) -> some View { content; Text("\\(name) \\(count)"); Button("Add \\(name)") { count += 1 } }
            }
            struct Field: View { @State private var on = false; var body: some View { Toggle("On", isOn: $on) } }
            struct Root: View {
                @State private var renders = 0
                var body: some View {
                    VStack {
                        Field().modifier(Counted(name: "a").concat(Counted(name: "b")))
                        Text("x").modifier(EmptyModifier())
                        Button("Render") { renders += 1 }
                    }
                }
            }
        """, [["tap", "On"], ["tap", "Add a"], ["tap", "Add b"], ["tap", "Add b"], ["tap", "Render"],
              ["expect", "a 1"], ["expect", "b 2"], ["value", "On", "on"], ["expect", "x"]])

    def test_views_show_without_their_metal_shaders(self):
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "Main.swift").write_text("""import SwiftUI
            struct Uniforms { var count: Int32 = 1 }
            extension Shader.Argument {
                static func uniforms(_ value: Uniforms) -> Shader.Argument {
                    var copy = value
                    return .data(Data(bytes: &copy, count: MemoryLayout<Uniforms>.stride))
                }
            }
            struct Root: View {
                var body: some View {
                    VStack {
                        Text("Wave").distortionEffect(ShaderLibrary.wave(.float(1.5), .float2(CGPoint(x: 1, y: 2))), maxSampleOffset: CGSize(width: 9, height: 9))
                        Text("Tint").colorEffect(ShaderLibrary.default.tint(.boundingRect, .uniforms(Uniforms()), .color(.red)))
                        Text("Off").layerEffect(ShaderLibrary.bundle(.main).off(.floatArray([1, 2])), maxSampleOffset: .zero, isEnabled: false)
                        Text("Burn").visualEffect { view, place in
                            view.offset(x: 1).layerEffect(ShaderLibrary.burn(.float(place.size.width)), maxSampleOffset: .zero).opacity(0.5)
                        }
                    }
                }
            }
        """)
        (work / "check.json").write_text(json.dumps({"check": [["expect", "Wave"], ["expect", "Tint"], ["expect", "Off"], ["expect", "Burn"]]}))
        result = subprocess.run([ROOT / "vphone", "swift", "Main.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
                                cwd=work, env=self.env, capture_output=True, text=True, timeout=180)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        reached = json.loads((work / "out/swift-host/report.json").read_text())["reached"]
        self.assertEqual(sorted(line.split(":")[0] for line in reached), ["ShaderLibrary.burn", "ShaderLibrary.tint", "ShaderLibrary.wave"])

    def test_an_app_opens_its_first_scene(self):
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "Main.swift").write_text("""import SwiftUI
            struct Tools: Commands {
                let isLong: Bool
                var body: some Commands {
                    SidebarCommands()
                    if isLong { CommandMenu("Tools") { Button("Never built") {} } }
                    CommandGroup(replacing: .newItem) { Button("New") {}.keyboardShortcut("n") }
                }
            }
            @main struct Main: App {
                @State private var count = 0
                var body: some Scene {
                    WindowGroup("Main", id: "main") { Button("Count \\(count)") { count += 1 }.hoverEffect(.lift).hoverEffect(isEnabled: false) }
                        .defaultSize(width: 1000, height: 650)
                        .windowResizability(.contentSize)
                        .commands { Tools(isLong: true) }
                    WindowGroup(id: "other") { Text("Second") }
                }
            }
        """)
        (work / "check.json").write_text(json.dumps({"check": [["tap", "Count 0"], ["expect", "Count 1"], ["absent", "Second"]]}))
        result = subprocess.run([ROOT / "vphone", "swift", "Main.swift", "--checks", "check.json", "--output", "out"],
                                cwd=work, env=self.env, capture_output=True, text=True, timeout=180)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_property_wrappers_of_the_app_keep_state_and_update_before_the_body(self):
        log = self.exercise("""
            final class Defaults: ObservableObject {
                @MainActor static let shared = Defaults()
                @Published var name = "one"
            }
            @propertyWrapper struct Default<T>: DynamicProperty {
                @ObservedObject private var defaults: Defaults
                private let path: ReferenceWritableKeyPath<Defaults, T>
                init(_ path: ReferenceWritableKeyPath<Defaults, T>, defaults: Defaults = .shared) { (self.path, self.defaults) = (path, defaults) }
                var wrappedValue: T {
                    get { defaults[keyPath: path] }
                    nonmutating set { defaults[keyPath: path] = newValue }
                }
                var projectedValue: Binding<T> { Binding(get: { defaults[keyPath: path] }, set: { defaults[keyPath: path] = $0 }) }
            }
            @propertyWrapper struct Doubled: DynamicProperty {
                @State private var count = 1
                private var twice = 0
                private let label: String
                init(_ label: String) { self.label = label }
                var wrappedValue: Int { get { twice } nonmutating set { count = newValue } }
                mutating func update() { twice = count * 2; print("update \\(label) \\(twice)") }
            }
            struct Child: View {
                @Doubled("first") private var first
                @Doubled("second") private var second
                @Default(\\.name) private var name
                var body: some View {
                    let _ = print("body \\(first) \\(second)")
                    Text("Sum \\(first + second) \\(name)")
                    Button("Raise") { first = 5 }
                    TextField("Name", text: $name)
                }
            }
            struct Root: View {
                @Default(\\.name) private var name
                var body: some View {
                    VStack { Child(); Button("Rename") { name = "two" }; Color.red.frame(width: 40, height: 40).clipShape(ContainerRelativeShape()) }
                }
            }
        """, [["expect", "Sum 4 one"], ["tap", "Raise"], ["expect", "Sum 12 one"], ["tap", "Rename"], ["expect", "Sum 12 two"],
              ["enter", "Name", "three"], ["expect", "Sum 12 three"]])
        # Entering text sets the binding twice, also with a plain `@ObservedObject`.
        self.assertEqual(log, [line for first in (2, 10, 10, 10, 10) for line in (f"update first {first}", "update second 2", f"body {first} 2")])

    def test_bindings_reach_members_elements_and_optionals(self):
        self.exercise("""
            struct Row: Identifiable { let id: String; var done = false }
            struct Draft { var name = ""; var rows = [Row(id: "a"), Row(id: "b")]; var note: String? }
            @Observable @MainActor final class Settings { var loud = false }
            struct Editor: View {
                @Binding var draft: Draft
                @Bindable var settings: Settings
                var body: some View {
                    TextField("Name", text: $draft.name)
                    ForEach($draft.rows) { $row in Toggle("Row \\(row.id)", isOn: $row.done) }
                    Toggle("Last", isOn: $draft.rows[1].done)
                    if let note = Binding($draft.note) { TextField("Note", text: note) }
                    Toggle("Loud", isOn: $settings.loud)
                    Button("Add note") { draft.note = "hi" }
                    Button("Drop row") { draft.rows.removeFirst() }
                }
            }
            struct Root: View {
                @State private var draft = Draft()
                @State private var settings = Settings()
                var body: some View {
                    VStack {
                        Text("\\(draft.name) \\(draft.rows.map { "\\($0.id) \\($0.done)" }.joined(separator: ", ")) \\(draft.note ?? "nil") \\(settings.loud)")
                        if draft.rows.count > 1 { Editor(draft: $draft, settings: settings) }
                    }
                }
            }
        """, [["enter", "Name", "Ann"], ["tap", "Row a"], ["tap", "Last"], ["tap", "Loud"], ["tap", "Add note"],
              ["enter", "Note", "bye"], ["expect", "Ann a true, b true bye true"], ["value", "Row b", "on"],
              ["tap", "Drop row"], ["expect", "Ann b true bye true"]])

    def test_new_id_starts_again(self):
        log = self.exercise("""
            struct Tally: View {
                @State private var count = 0
                var body: some View { Text("Count \\(count)").onAppear { print("appear") }; Button("Add") { count += 1 } }
            }
            struct Root: View {
                @State private var id = 1
                @State private var renders = 0
                var body: some View {
                    VStack { Tally() }.id(id)
                    Button("Next") { id += 1 }
                    Button("Back") { id -= 1 }
                    Button("Render") { renders += 1 }
                }
            }
        """, [["tap", "Add"], ["tap", "Render"], ["expect", "Count 1"], ["tap", "Next"], ["expect", "Count 0"], ["tap", "Add"],
              ["tap", "Back"], ["expect", "Count 0"]])
        self.assertEqual(log, ["appear"] * 3)

    def test_preferences_join_in_view_order_and_the_outer_value_wins(self):
        log = self.exercise("""
            struct Names: PreferenceKey {
                static let defaultValue = "none"
                static func reduce(value: inout String, nextValue: () -> String) { value += "," + nextValue() }
            }
            struct Root: View {
                @State private var extra = false
                @State private var none = false
                @State private var names = "unset"
                var body: some View {
                    VStack {
                        VStack {
                            if !none {
                                Text("a").preference(key: Names.self, value: "a")
                                VStack { Text("b").preference(key: Names.self, value: "b") }.preference(key: Names.self, value: "B")
                                if extra { Text("c").preference(key: Names.self, value: "c").transformPreference(Names.self) { $0 += "!" } }
                                Text("d").background(Text("e").preference(key: Names.self, value: "e"))
                            }
                        }.onPreferenceChange(Names.self) { print($0); names = $0 }
                        Text("Names \\(names)")
                        Text("silent").onPreferenceChange(Names.self) { print("silent \\($0)") }
                        Button("Extra") { extra.toggle() }
                        Button("None") { none.toggle() }
                    }
                }
            }
        """, [["expect", "Names a,B,e"], ["tap", "Extra"], ["expect", "Names a,B,c!,e"], ["tap", "None"], ["expect", "Names none"]])
        self.assertEqual(log, ["a,B,e", "a,B,c!,e", "none"])

    def test_changes_and_tasks_follow_apples_order(self):
        log = self.exercise("""
            struct Leaf: View {
                let name: String, value: Int
                var body: some View {
                    Text("\\(name) \\(value)")
                        .onAppear { print("appear \\(name)") }
                        .onDisappear { print("disappear \\(name)") }
                        .onChange(of: value, initial: true) { old, new in print("change \\(name) \\(old) \\(new)") }
                        .task(id: value) {
                            print("task \\(name) \\(value)")
                            do { try await Task.sleep(for: .seconds(600)) } catch { print("cancelled \\(name) \\(value)") }
                        }
                }
            }
            struct Root: View {
                @State private var value = 0
                @State private var shown = true
                @State private var note = "waiting"
                var body: some View {
                    VStack {
                        Text(note).task { await Task.yield(); note = "ready" }
                        Button("Add") { value += 1 }
                        Button("Hide") { shown = false }
                        if shown { Leaf(name: "a", value: value); Leaf(name: "b", value: 0) }
                    }.onChange(of: value) { print("parent \\(value)") }
                }
            }
        """, [["expect", "ready"], ["tap", "Add"], ["tap", "Hide"], ["expect", "ready"]])
        self.assertEqual(log, [
            "appear b", "change b 0 0", "task b 0", "appear a", "change a 0 0", "task a 0",
            "parent 1", "change a 0 1", "task a 1", "cancelled a 0",
            "disappear a", "disappear b", "cancelled a 1", "cancelled b 0",
        ])

    def test_changes_run_inside_out_and_what_an_if_holds_last(self):
        log = self.exercise("""
            struct Leaf: View {
                let name: String, value: Int
                var body: some View { Text(name).onChange(of: value) { print("\\(name) \\(value)") } }
            }
            struct Old: View {
                let value: Int
                var body: some View { Text("Old").onChange(of: value) { new in print("old \\(value) new \\(new)") } }
            }
            struct Root: View {
                @State private var value = 0
                var body: some View {
                    VStack {
                        Leaf(name: "first", value: value)
                        Old(value: value)
                        if value >= 0 { Leaf(name: "held", value: value) }
                        Button("Add") { value += 1 }
                    }
                    .onChange(of: value) { print("inner") }
                    .onChange(of: value) { print("outer") }
                }
            }
        """, [["tap", "Add"], ["expect", "Old"]])
        self.assertEqual(log, ["old 0 new 1", "first 1", "inner", "outer", "held 1"])

    def test_change_that_never_settles_fails(self):
        self.exercise("""
            struct Root: View {
                @State private var n = 0
                var body: some View { VStack { Text("n"); Button("Go") { n += 1 } }.onChange(of: n) { n += 1 } }
            }
        """, [["expect", "n"], ["tap", "Go"], ["expect", "n"]], error="never settles")

    def test_saved_values_convert_and_reset_like_user_defaults(self):
        self.exercise("""
            enum Mode: String { case one, two }
            struct Reader: View { @AppStorage("score") private var score = 99; var body: some View { Text("Reader \\(score)") } }
            struct Root: View {
                @AppStorage("score") private var score = 7
                @AppStorage("mode") private var mode = Mode.one
                @AppStorage("name") private var name: String?
                @AppStorage("site") private var site = URL(string: "https://example.com/a")!
                @AppStorage("on", store: UserDefaults(suiteName: "vphone.test")) private var on = false
                @SceneStorage("tab") private var tab = "first"
                var body: some View {
                    VStack {
                        Text("\\(score) \\(mode) \\(name ?? "nil") \\(site.absoluteString) \\(on) \\(tab)")
                        Reader()
                        Toggle("On", isOn: $on)
                        Button("Change") { score += 1; mode = .two; name = "Ann"; site = URL(string: "https://example.com/b")!; tab = "last" }
                        Button("Outside") { UserDefaults.standard.set("12", forKey: "score"); UserDefaults.standard.set("three", forKey: "mode") }
                        Button("Reset") { UserDefaults.standard.removeObject(forKey: "score"); name = nil }
                    }
                }
            }
        """, [["expect", "7 one nil https://example.com/a false first"], ["expect", "Reader 99"], ["tap", "Change"], ["tap", "On"],
              ["expect", "8 two Ann https://example.com/b true last"], ["expect", "Reader 8"], ["tap", "Outside"],
              ["expect", "12 one Ann https://example.com/b true last"], ["tap", "Reset"], ["expect", "Reader 99"],
              ["expect", "7 one nil https://example.com/b true last"]])


if __name__ == "__main__":
    unittest.main()
