"""Write random SwiftUI apps, and play the same random actions on two processes of one app.

One process runs only the bodies that need it. The other sets VPHONE_REBUILD and runs every body for every screen.
Usage: random_views.py FIRST_SEED COUNT [STEPS]
"""

import argparse
import json
import os
import random
import re
import runpy
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

MODELS = """import SwiftUI
import Combine
import Observation

struct Pair: Equatable { var left = 0; var right = "r" }
struct Loose { var number = 0; var words = ["w"] }
struct Entry: Identifiable, Hashable { let id: Int; var count = 0 }
enum Mode: Equatable { case plain, counted(Int), named(String) }

@Observable final class Model {
    var number = 0
    var flag = false
    var text = "t"
    var entries = [Entry(id: 1), Entry(id: 2), Entry(id: 3)]
    var next: Model?
    init(deep: Int = 1) { if deep > 0 { next = Model(deep: deep - 1) } }
}
final class Store: ObservableObject {
    @Published var number = 0
    @Published var flag = false
    @Published var text = "t"
    @Published var entries = [Entry(id: 4), Entry(id: 5)]
    var quiet = 0 { willSet { objectWillChange.send() } }
}

private struct LevelKey: EnvironmentKey { static let defaultValue = 0 }
private struct WordKey: EnvironmentKey { static let defaultValue = "w" }
private struct LooseKey: EnvironmentKey { static let defaultValue = Loose() }
extension EnvironmentValues {
    var level: Int { get { self[LevelKey.self] } set { self[LevelKey.self] = newValue } }
    var word: String { get { self[WordKey.self] } set { self[WordKey.self] = newValue } }
    var loose: Loose { get { self[LooseKey.self] } set { self[LooseKey.self] = newValue } }
}
struct Sum: PreferenceKey {
    static let defaultValue = 0
    static func reduce(value: inout Int, nextValue: () -> Int) { value += nextValue() }
}
struct Names: PreferenceKey {
    static let defaultValue: [String] = []
    static func reduce(value: inout [String], nextValue: () -> [String]) { value += nextValue() }
}
struct Marked: ViewModifier {
    let tag: String
    let number: Int
    @State private var taps = 0
    @Environment(\\.level) private var level
    @EnvironmentObject private var store: Store
    func body(content: Content) -> some View {
        VStack {
            content
            Button("\\(tag) \\(number) \\(taps) \\(level) \\(store.number)") { taps += 1 }
        }
        .preference(key: Sum.self, value: taps)
    }
}

// These get nothing from the view around them, so only a change to what they read can run them again. Each reads one
// thing, because a view that runs again for one reason would hide that another is missed.
struct ReadsLevel: View {
    @Environment(\\.level) private var level
    var body: some View { Text("level \\(level)").preference(key: Sum.self, value: level) }
}
struct ReadsWord: View {
    @Environment(\\.word) private var word
    var body: some View { Text("word \\(word)").preference(key: Names.self, value: [word]) }
}
struct ReadsLoose: View { @Environment(\\.loose) private var loose; var body: some View { Text("loose \\(loose.number) \\(loose.words)") } }
struct ReadsStore: View { @EnvironmentObject private var store: Store; var body: some View { Text("store \\(store.number) \\(store.text)") } }
struct ReadsModel: View { @Environment(Model.self) private var model; var body: some View { Text("model \\(model.number) \\(model.text)") } }
struct ReadsDefaults: View { @AppStorage("number") private var number = 0; var body: some View { Text("defaults \\(number)") } }
struct ReadsScene: View { @SceneStorage("number") private var number = 3; var body: some View { Text("scene \\(number)") } }
struct Writes: View { var body: some View { Text("writes").preference(key: Sum.self, value: 100).preference(key: Names.self, value: ["fixed"]) } }
// The buttons inside change the views around this one, which is skipped and has to stay on screen.
struct Presents: View {
    @State private var on = false
    @State private var asks = false
    @EnvironmentObject private var store: Store
    @Environment(\\.level) private var level
    var body: some View {
        Button("sheet \\(level)") { on = true }
            .sheet(isPresented: $on) { VStack { ReadsLevel(); ReadsStore(); Button("store in sheet") { store.number += 1 }; Button("ask") { asks = true } }
                .alert("Sure \\(store.number)", isPresented: $asks) { Button("Yes") { store.number += 1 }; Button("No", role: .cancel) {} } }
    }
}
// Tabs, bar items and options that a view of its own adds, so that they are missing if it is skipped carelessly.
struct Named: View {
    let name: String
    @State private var visits = 0
    @EnvironmentObject private var store: Store
    var body: some View {
        VStack { Text("page \\(name) \\(visits) \\(store.number)"); Button("add \\(name)") { store.number += 1 } }
            .onAppear { visits += 1 }.tabItem { Text("tab \\(name) \\(store.number % 3)") }.tag(name)
    }
}
struct Tabbed: View {
    @State private var tab = "one"
    var body: some View {
        TabView(selection: $tab) { Named(name: "one"); Named(name: "two"); Text("page three").tabItem { Text("tab three") }.tag("three") }
        Button("jump") { tab = tab == "two" ? "nowhere" : "two" }
    }
}
struct Barred: View {
    @EnvironmentObject private var store: Store
    @Environment(\\.level) private var level
    var body: some View {
        Text("bars").toolbar { ToolbarItem(placement: .topBarLeading) { Button("bar \\(store.number) \\(level)") { store.number += 1 } }; ToolbarItem(placement: .bottomBar) { Text("below \\(store.number % 5)") } }
    }
}
struct Choices: View { @EnvironmentObject private var store: Store; var body: some View { Text("choice \\(store.number % 4)").tag(0); Text("other").tag(1) } }
struct Chooses: View {
    @State private var choice = 0
    var body: some View { Picker("choose", selection: $choice) { Choices() }.pickerStyle(.segmented) }
}
struct Opens: View { var body: some View { Presents(); Tabbed(); Barred(); Chooses() } }
// Screens above the first one. Values, links and bindings open them.
struct Routes: View {
    @State private var on = false
    @State private var entry: Entry?
    @EnvironmentObject private var store: Store
    var body: some View {
        NavigationLink("route \\(store.number)", value: store.number)
        NavigationLink("bound", isActive: $on) { Routed(name: "bound \\(store.text)") }
        Button("item") { entry = Entry(id: store.number) }
            .navigationDestination(for: Int.self) { Routed(name: "number \\($0)") }
            .navigationDestination(for: String.self) { Routed(name: "word \\($0)") }
            .navigationDestination(item: $entry) { Routed(name: "entry \\($0.id) \\(store.number)") }
    }
}
struct Routed: View {
    let name: String
    @State private var visits = 0
    @Environment(\\.dismiss) private var dismiss
    @EnvironmentObject private var store: Store
    var body: some View {
        VStack { Text("\\(name) \\(visits) \\(store.number)"); ReadsLevel(); NavigationLink("next", value: "w\\(store.number)"); NavigationLink("inner") { Routed(name: "inner") }
            Button("add") { store.number += 1 }; Button("close") { dismiss() } }
            .navigationTitle(name).onAppear { visits += 1 }
    }
}
// A list that can be edited, with rows that can be selected by their IDs or tags.
struct ReadsMode: View { @Environment(\\.editMode) private var mode; var body: some View { Text("mode \\(mode?.wrappedValue.isEditing == true)") } }
struct Picked<Rows: View>: View {
    let name: String
    let isSingle: Bool
    let rows: Rows
    @State private var one: Int?
    @State private var many = Set<Int>()
    @State private var mode = EditMode.inactive
    init(name: String, isSingle: Bool, @ViewBuilder rows: () -> Rows) { (self.name, self.isSingle, self.rows) = (name, isSingle, rows()) }
    var body: some View {
        Text("\\(name) picks \\(one ?? -1) \\(many.sorted())"); ReadsMode(); EditButton()
        if isSingle { List(selection: $one) { rows; ReadsMode() } } else { List(selection: $many) { rows; ReadsMode() }.environment(\\.editMode, $mode) }
        Button("\\(name) edits") { mode = mode.isEditing ? .inactive : .active }
    }
}
struct Unchanging: View {
    var body: some View { ReadsLevel(); ReadsWord(); ReadsLoose(); ReadsStore(); ReadsModel(); ReadsDefaults(); ReadsScene(); Writes() }
}
"""

# Properties that get their value from further out or from storage: declaration, how the body can use it, and its type.
OUTSIDE = [
    ("@Environment(\\.level) private var {}", "read", "Int"),
    ("@Environment(\\.word) private var {}", "read", "String"),
    ("@Environment(\\.loose) private var {}", "read", "Loose"),
    ("@Environment(\\.isEnabled) private var {}", "read", "Bool"),
    ("@Environment(Model.self) private var {}", "model", "Model"),
    ("@EnvironmentObject private var {}: Store", "store", "Store"),
    ('@AppStorage("number") private var {} = 0', "state", "Int"),
    ('@AppStorage("text") private var {} = "s"', "state", "String"),
    ('@SceneStorage("flag") private var {} = false', "state", "Bool"),
    ('@SceneStorage("number") private var {} = 3', "state", "Int"),
]

# How each kind of property is declared, and what it gives a body: expression -> type.
MEMBERS = {
    "Int": {"{}": "Int"},
    "Bool": {"{}": "Bool"},
    "String": {"{}": "String"},
    "Pair": {"{}.left": "Int", "{}.right": "String", "{}": "Pair"},
    "Loose": {"{}.number": "Int", "{}.words[0]": "String", "{}": "Loose"},
    "[Entry]": {"{}": "[Entry]", "{}.count": "=Int"},
    "Mode": {"{}": "Mode"},
    "Model": {"{}.number": "Int", "{}.flag": "Bool", "{}.text": "String", "{}.entries": "[Entry]", "{}": "=Model",
              "({}.next ?? {})": "=Model", "({}.next ?? {}).number": "Int", "({}.next ?? {}).text": "String"},
    "Store": {"{}.number": "Int", "{}.flag": "Bool", "{}.text": "String", "{}.entries": "[Entry]", "{}.quiet": "Int",
              "{}": "=Store"},
}
START = {"Int": "0", "Bool": "false", "String": '"s"', "Pair": "Pair()", "Loose": "Loose()", "Mode": "Mode.plain",
         "[Entry]": "[Entry(id: 7), Entry(id: 8)]", "Model": "Model()"}
VALUES = [kind for kind in MEMBERS if kind not in ("Model", "Store")]


class View:
    """One generated view type: its properties, and the expressions its body can use."""

    def __init__(self, rng, index):
        self.name = f"View{index}"
        self.fields = []
        self.takes = []
        for i in range(rng.randint(1, 4)):
            how = rng.choice(["let", "let", "binding", "model", "store", "action"])
            kind = {"model": "Model", "store": "Store", "action": "() -> Void"}.get(how) or rng.choice(VALUES)
            name = f"p{i}"
            self.takes.append((name, how, kind))
            declared = {"binding": "@Binding var", "store": "@ObservedObject var"}.get(how, "let")
            self.fields.append(f"{declared} {name}: {kind}")
        self.own = []
        for i in range(rng.randint(0, 2)):
            kind = rng.choice([*VALUES, "Model", "Store"])
            wrapper = "@StateObject" if kind == "Store" else "@State"
            start = "Store()" if kind == "Store" else START[kind]
            self.own.append((f"s{i}", "state", kind))
            self.fields.append(f"{wrapper} private var s{i}: {kind} = {start}")
        for i, (declared, how, kind) in enumerate(rng.sample(OUTSIDE, rng.randint(0, 3))):
            self.own.append((f"e{i}", how, kind))
            self.fields.append(declared.format(f"e{i}"))
        self.focus = rng.random() < 0.15
        if self.focus:
            self.fields.append("@FocusState private var focused: Bool")


class Writer:
    def __init__(self, rng, views):
        self.rng, self.views, self.labels = rng, views, 0
        self.stacked = rng.random() < 0.7

    def label(self):
        self.labels += 1
        return self.labels

    def readable(self, names, kind):
        """Expressions of a type. Names map to a property kind."""
        found = []
        for name, (_, of) in names.items():
            for text, gives in MEMBERS.get(of, {}).items():
                if gives.lstrip("=") == kind:
                    found.append(text.replace("{}", name))
        return found

    def writable(self, names, kind):
        found = []
        for name, (how, of) in names.items():
            for text, gives in MEMBERS.get(of, {}).items():
                if gives == kind and (how in ("state", "binding", "model", "store") and of in ("Model", "Store")
                                      or how in ("state", "binding")):
                    found.append(text.replace("{}", name))
        return found

    def value(self, names, kind, depth=0):
        rng = self.rng
        known = self.readable(names, kind)
        if depth < 2 and rng.random() < 0.25:
            flag = self.value(names, "Bool", 2)
            return f"({flag} ? {self.value(names, kind, depth + 1)} : {self.value(names, kind, depth + 1)})"
        if known and rng.random() < 0.85:
            return rng.choice(known)
        number = rng.choice(self.readable(names, "Int") or ["0"])
        made = {
            "Int": f"({number} / 2)", "Bool": f"({number} % 2 == 1)",
            "String": f'"a string that is longer than fifteen bytes {{\\({number} / 2)}}"'.replace("{", "[").replace("}", "]"),
            "Pair": f'Pair(left: {number} / 3, right: "p")', "Loose": f'Loose(number: {number} / 2, words: ["x"])',
            "Mode": rng.choice([f"Mode.counted({number} / 2)", 'Mode.named("m")', "Mode.plain"]),
            "[Entry]": f"[Entry(id: 9, count: {number}), Entry(id: {number} % 3 + 10)]",
        }
        return made[kind]

    def action(self, names):
        rng = self.rng
        lines = []
        for _ in range(rng.randint(1, 2)):
            kind = rng.choice([kind for kind in VALUES if self.writable(names, kind)] or [None])
            calls = [name for name, (how, _) in names.items() if how == "action"]
            if calls and (kind is None or rng.random() < 0.3):
                lines.append(f"{rng.choice(calls)}()")
            elif kind:
                target = rng.choice(self.writable(names, kind))
                lines.append({
                    "Int": rng.choice([f"{target} += 1", f"{target} = {target}", f"{target} += 2"]),
                    "Bool": f"{target}.toggle()", "String": f'{target} = {target}.count > 24 ? "t" : {target} + "+"',
                    "Pair": rng.choice([f"{target}.left += 1", f'{target}.right += "."']),
                    "Loose": rng.choice([f"{target}.number += 1", f'{target}.words[0] += "."']),
                    "Mode": f"{target} = {self.value(names, 'Mode')}",
                    "[Entry]": rng.choice([
                        f"{target}.reverse()", f"if !{target}.isEmpty {{ {target}[0].count += 1 }}",
                        f"if {target}.count > 1 {{ {target}.removeFirst() }}",
                        f"if {target}.count < 9 {{ {target}.append(Entry(id: ({target}.map(\\.id).max() ?? 0) + 1)) }}"]),
                }[kind])
        return "; ".join(lines) or "_ = 0"

    def binding(self, names, kind):
        rng = self.rng
        ways = []
        for name, (how, of) in names.items():
            if how in ("state", "binding") and of == kind:
                ways.append(f"${name}")
            if of == "Store" and how in ("state", "store"):
                ways += [f"${name}.{text[3:]}" for text, gives in MEMBERS["Store"].items() if gives == kind and text != "{}"]
        targets = self.writable(names, kind)
        if targets:
            target = rng.choice(targets)
            ways.append(f"Binding(get: {{ {target} }}, set: {{ {target} = $0 }})")
        return rng.choice(ways) if ways else f".constant({self.value(names, kind)})"

    def child(self, names, below, tag):
        """A child view with inputs made from what this body knows."""
        choices = self.views[below + 1:]
        if not choices:
            return self.text(names)
        view = self.rng.choice(choices)
        inputs = [f"tag: {tag}"]
        for name, how, kind in view.takes:
            if how == "let":
                given = self.value(names, kind)
            elif how == "binding":
                given = self.binding(names, kind)
            elif how == "action":
                passed = [n for n, (h, _) in names.items() if h == "action"]
                given = self.rng.choice(passed) if passed and self.rng.random() < 0.4 else f"{{ {self.action(names)} }}"
            else:
                known = self.readable(names, kind)
                if not known:
                    return self.text(names)
                given = self.rng.choice(known)
            inputs.append(f"{name}: {given}")
        return f"{view.name}({', '.join(inputs)})"

    def text(self, names):
        parts = [f"\\({self.value(names, self.rng.choice(['Int', 'String', 'Bool', 'Pair', 'Loose', 'Mode']))})"
                 for _ in range(self.rng.randint(1, 2))]
        # String(describing:) of a nested literal would need escapes, so values go through a helper.
        return "Text(show(" + ", ".join(part[2:-1] for part in parts) + "))"

    def drawing(self, names, inside):
        """A drawing modifier whose arguments come from what this body knows."""
        rng = self.rng
        flag, number = self.value(names, "Bool"), f"small({self.value(names, 'Int')})"
        color = f"color({flag})"
        gradient = f"LinearGradient(colors: [{color}, .green], startPoint: .top, endPoint: .bottom)"
        return "." + rng.choice([
            f"lineLimit(1 + {self.value(names, 'Int')} % 3)", f"multilineTextAlignment({flag} ? .center : .trailing)",
            f"textCase({flag} ? .uppercase : nil)", f"lineSpacing({number})", f"underline({flag}, color: {color})", f"tracking({number})",
            f"minimumScaleFactor({number} / 9)", f"italic({flag})", f"tint({color})",
            f"overlay {{ ProgressView(\"p\", value: {number}, total: 8) }}", f"overlay {{ Text(\"a\").bold({flag}) + Text(\"b\").foregroundColor({color}) }}",
            f"animation(.default, value: {flag})", f"transition({flag} ? .opacity : .slide)", f"opacity({flag} ? 1 : 0.5)", f"opacity({number} / 8)", f"offset(x: {number}, y: 2)", f"position(x: {number}, y: 9)",
            f"scaleEffect({number} / 4)", f"rotationEffect(.degrees({number}))", f"blur(radius: {number})", f"zIndex({number})",
            f"shadow(color: {color}, radius: {number})", f"foregroundStyle({gradient})", f"clipShape(.rect(cornerRadius: {number}))",
            f"clipShape(Circle().inset(by: {number}))", f"mask {{ Rectangle().opacity({number} / 8) }}",
            f"background({gradient}, in: Capsule())", f"overlay({color}.opacity(0.2))", f"overlay {{ {inside()} }}",
            f"background {{ {inside()} }}", f"overlay {{ Circle().trim(from: 0, to: {number} / 8).stroke({gradient}, lineWidth: {number}) }}",
            f"overlay {{ Path {{ $0.addArc(center: .zero, radius: 9, startAngle: .zero, endAngle: .degrees({number}), clockwise: {flag}) }}.stroke({color}) }}",
            f"clipShape(Path(CGRect(x: 0, y: 0, width: {number}, height: 9)))",
            f"overlay {{ RoundedRectangle(cornerRadius: {number}).strokeBorder({color}, style: StrokeStyle(lineWidth: 2, dash: [{number} + 1])) }}",
        ])

    def list(self, names, inside, n):
        """A list with sections, row modifiers, and rows named `s` that a step can swipe and move."""
        rng = self.rng
        kept = self.writable(names, "[Entry]")
        entries = rng.choice(kept) if kept else self.value(names, "[Entry]")
        row = f"row{n}"
        rows = f'ForEach({entries}) {{ {row} in Text(tag + ".s{n}r\\({row}.id)").deleteDisabled({self.value(names, "Bool")}) }}'
        if kept:
            rows += f"\n.onDelete {{ {entries}.remove(atOffsets: $0) }}\n.onMove {{ {entries}.move(fromOffsets: $0, toOffset: $1) }}"
        actions = f'Text(tag + ".s{n}").swipeActions {{ Button(tag + ".w{n}") {{ {self.action(names)} }} }}'
        color, number = f"color({self.value(names, 'Bool')})", f"small({self.value(names, 'Int')})"
        trait = rng.choice(["", f".listRowBackground({color})", f".listRowInsets(EdgeInsets(top: {number}, leading: 0, bottom: 0, trailing: 0))",
                            f".listRowSeparatorTint({color})", f".listRowBackground(VStack {{ {inside()} }})"])
        holder = rng.choice(["List", "Form", f'Picked(name: tag + ".e{n}", isSingle: {self.value(names, "Bool")})'])
        return (f"{holder} {{ {inside()}\nSection {{ {actions}\n{rows} }} header: {{ {self.text(names)} }}\n"
                f"Section(show({self.value(names, 'String')})) {{ {inside()} }}{trait} }}"
                + rng.choice(["", ".listStyle(.plain)", f".listRowSpacing({number})"]))

    def content(self, names, below, depth, links=False):
        rng, n = self.rng, self.label()
        tag = f'tag + ".{n}"'
        kinds = ["text"] * 3 + ["child"] * 5 + ["button"] * 4 + ["toggle", "field", "binding text", "appear", "receive",
                                                              "write", "write", "change", "task"]
        if depth < 3:
            kinds += ["environment"] * 3 + ["unchanging"] * 2 + ["object", "listen", "listen", "layer", "transform", "id", "modifier", "sheet", "alert", "item"]
            kinds += ["drawing"] * 3 + ["if"] * 2 + ["else"] * 2 + ["stack"] * 2 + ["rows"] * 2 + ["child rows"] * 2 + ["card"] + ["list"] * 2 + ["lazy"] * 2 + ["reader"] * 2
        if links:
            kinds += ["link"] * 4
        kind = rng.choice(kinds)
        inside = lambda: self.content(names, below, depth + 1, links)
        if kind == "child":
            return self.child(names, below, tag)
        if kind == "button":
            title = f'tag + ".b{n}"'
            if rng.random() < 0.3:
                return f"Button({title}) {{ {self.action(names)} }}.disabled({self.value(names, 'Bool')})"
            if rng.random() < 0.2:
                return f"Button({title}) {{ withAnimation {{ {self.action(names)} }} completion: {{ {self.action(names)} }} }}"
            return f"Button({title}) {{ {self.action(names)} }}"
        if kind == "toggle":
            return f'Toggle(tag + ".t{n}", isOn: {self.binding(names, "Bool")})'
        if kind == "field":
            return f'TextField(tag + ".f{n}", text: {self.binding(names, "String")})'
        if kind == "binding text":
            return f"Text({self.binding(names, 'String') if self.writable(names, 'String') else '.constant(tag)'}.wrappedValue)" \
                .replace("(.constant", "(Binding.constant")
        if kind == "appear":
            return f"{self.text(names)}.{rng.choice(['onAppear', 'onDisappear'])} {{ {self.action(names)} }}"
        if kind == "receive":
            stores = self.readable(names, "Store")
            if not stores:
                return self.text(names)
            store, field = rng.choice(stores), rng.choice(["number", "flag", "text"])
            own = [name for name, (how, of) in names.items() if how == "state" and of == "Int"]
            action = f"{rng.choice(own)} += 1" if own else "_ = 0"
            return f"{self.text(names)}.onReceive({store}.${field}) {{ _ in {action} }}"
        own = [name for name, (how, of) in names.items() if how == "state" and of == "Int"]
        if kind == "environment":
            key, of = rng.choice([("level", "Int"), ("word", "String"), ("loose", "Loose")])
            if rng.random() < 0.2:
                return f"Group {{ {inside()} }}.transformEnvironment(\\.level) {{ $0 += {self.value(names, 'Int')} }}"
            return f"Group {{ {inside()} }}.environment(\\.{key}, {self.value(names, of)})"
        if kind == "unchanging":
            return (f"Unchanging().environment(\\.level, {self.value(names, 'Int')}).environment(\\.word, {self.value(names, 'String')})"
                    f".environment(\\.loose, {self.value(names, 'Loose')})")
        if kind in ("sheet", "alert"):
            how = rng.choice(["sheet", "fullScreenCover"]) if kind == "sheet" else rng.choice(["alert", "confirmationDialog"])
            shown, close = self.binding(names, "Bool"), f"Button({tag} + \".close\") {{ {self.action(names)} }}"
            given = "" if kind == "sheet" else f'{self.value(names, "String")}, '
            return f"{self.text(names)}.{how}({given}isPresented: {shown}) {{ {close if kind == 'alert' else inside() + '; ' + close} }}"
        if kind == "item":
            targets = [name for name, (how, of) in names.items() if of == "[Entry]" and how in ("state", "binding")]
            if not targets:
                return self.text(names)
            item = f"Binding(get: {{ {targets[0]}.count % 2 == 1 ? {targets[0]}.first : nil }}, set: {{ if $0 == nil {{ {targets[0]} = [] }} }})"
            return f"{self.text(names)}.sheet(item: {item}) {{ found in Text(show(found, {self.value(names, 'Int')})); {inside()} }}"
        if kind == "object":
            name, of = rng.choice([("environment", "Model"), ("environmentObject", "Store")])
            objects = self.readable(names, of)
            return f"Group {{ {inside()} }}.{name}({rng.choice(objects)})" if objects else self.text(names)
        if kind == "write":
            if rng.random() < 0.3:
                return f"{self.text(names)}.preference(key: Names.self, value: [{self.value(names, 'String')}])"
            return f"{self.text(names)}.preference(key: Sum.self, value: {self.value(names, 'Int')})"
        if kind == "listen":
            if not own:
                return self.text(names)
            return f"Group {{ {inside()} }}.onPreferenceChange(Sum.self) {{ {rng.choice(own)} = $0 % 5 }}"
        if kind == "layer":
            where = rng.choice(["overlay", "background"])
            key = rng.choice(["Sum", "Names"])
            return f"VStack {{ {inside()} }}.{where}PreferenceValue({key}.self) {{ found in Text(show(found, {self.value(names, 'Int')})) }}"
        if kind == "transform":
            return f"Group {{ {inside()} }}.transformPreference(Sum.self) {{ $0 += {self.value(names, 'Int')} }}"
        if kind == "id":
            return f"Group {{ {inside()} }}.id({self.value(names, 'Int')} / 2)"
        if kind == "modifier":
            return f"Group {{ {inside()} }}.modifier(Marked(tag: {tag}, number: {self.value(names, 'Int')}))"
        if kind == "change":
            action = f"{{ {self.action(names)} }}"
            return f"{self.text(names)}.onChange(of: {self.value(names, rng.choice(['Int', 'String', 'Bool']))}) {action}"
        if kind == "task":
            return f"{self.text(names)}.task(id: {self.value(names, 'Int')}) {{ {self.action(names)} }}"
        if kind == "if":
            return f"if {self.value(names, 'Bool')} {{ {inside()} }}"
        if kind == "else":
            return f"if {self.value(names, 'Bool')} {{ {inside()} }} else {{ {inside()} }}"
        if kind == "stack":
            stack = rng.choice(["VStack", "HStack", "Group"])
            return f"{stack} {{ {inside()}\n{inside()} }}" + rng.choice(["", ".padding(4)", ".bold()"])
        if kind == "drawing":
            return f"VStack {{ {inside()} }}{self.drawing(names, inside)}"
        if kind == "list":
            return self.list(names, inside, n)
        if kind == "lazy":
            rows = f"ForEach(0..<{rng.randint(5, 40)}, id: \\.self) {{ far{n} in {self.child(names | {f'far{n}': ('let', 'Int')}, below, f'tag + \".{n}f\\(far{n})\"')} }}"
            holder = rng.choice(["LazyVStack", "LazyVStack(spacing: 3)", "LazyVGrid(columns: [GridItem(.adaptive(minimum: 90)), GridItem(.fixed(60))])",
                                 "List", "LazyHStack"])
            body = f"{holder} {{ {inside()}\n{rows} }}"
            around = {"List": body, "LazyHStack": f"ScrollView(.horizontal) {{ {body} }}"}.get(holder, f"ScrollView {{ {body} }}")
            return f"{around}.frame(height: {rng.choice([120, 300])})"
        if kind == "reader":
            wide = f"Int(space{n}.{rng.choice(['size.width', 'size.height', 'frame(in: .global).minY', 'frame(in: .local).maxX'])})"
            body = f"GeometryReader {{ space{n} in Text(show({wide}, {self.value(names, 'Int')})); {inside()} }}"
            if rng.random() < 0.3:
                return f"{self.text(names)}.background({body})"
            return body + rng.choice(["", f".frame(width: 90 + 10 * small({self.value(names, 'Int')}), height: 60)", ".frame(height: 80)"])
        if kind == "card":
            return f"Card(tag: {tag}, number: {self.value(names, 'Int')}) {{ {inside()} }}"
        if kind == "link":
            to = self.child(names, below, tag)
            return f'NavigationLink(tag + ".l{n}") {{ {to} }}' if to.startswith("View") else self.text(names)
        if kind == "rows":
            row = f"row{n}"
            return f"ForEach({self.value(names, '[Entry]')}) {{ {row} in Text(show({row}.count, {self.value(names, 'Int')})) }}"
        if kind == "child rows":
            row = f"row{n}"
            more = dict(names)
            more[row + ".count"] = ("let", "Int")
            to = self.child(more, below, f'tag + ".{n}r\\({row}.id)"')
            return f"ForEach({self.value(names, '[Entry]')}) {{ {row} in {to} }}"
        return self.text(names)

    def view(self, index):
        rng, view = self.rng, self.views[index]
        names = {name: (how, kind) for name, how, kind in [*view.takes, *view.own]}
        body = "\n        ".join(self.content(names, index, 0, links=index == 0 and self.stacked) for _ in range(rng.randint(2, 4)))
        if view.focus:
            texts = [name for name, (how, of) in names.items() if of == "String" and how in ("state", "binding")]
            bound = f"${texts[0]}" if texts else '.constant("c")'
            body += (f'\n        TextField(tag + ".focus", text: {bound}).focused($focused)'
                     f'\n        Text(focused ? "focused" : "idle")\n        Button(tag + ".leave") {{ focused = false }}')
        fields = "\n    ".join(["let tag: String", *view.fields])
        return f"struct {view.name}: View {{\n    {fields}\n    var body: some View {{\n        {body}\n    }}\n}}\n"


def source(seed):
    rng = random.Random(seed)
    views = [View(rng, i) for i in range(rng.randint(4, 8))]
    writer = Writer(rng, views)
    parts = [MODELS, "func small(_ number: Int) -> Double { Double(number % 9) }\nfunc color(_ flag: Bool) -> Color { flag ? .red : .blue }\n",
             "func show(_ values: Any...) -> String { values.map { \"\\($0)\" }.joined(separator: \" | \") }\n",
             "struct Card<Content: View>: View {\n    let tag: String\n    let number: Int\n    @ViewBuilder let content: Content\n"
             "    @State private var taps = 0\n    var body: some View {\n        VStack { Text(\"card \\(number)\"); content; "
             "Button(tag + \".card \\(taps)\") { taps += 1 } }\n    }\n}\n"]
    parts += [writer.view(i) for i in range(len(views))]
    root = [("n", "state", "Int"), ("b", "state", "Bool"), ("t", "state", "String"), ("e", "state", "[Entry]"),
            ("p", "state", "Pair"), ("m", "state", "Model"), ("o", "state", "Store")]
    names = {name: (how, kind) for name, how, kind in root}
    fields = [f"@State private var {name} = {START[kind]}" for name, _, kind in root[:-1]] + ["@StateObject private var o = Store()"]
    fields += ["@State private var total = 0", "@State private var joined: [String] = []", '@SceneStorage("number") private var scene = 3']
    shared = ["Unchanging().environment(\\.level, n).environment(\\.word, t)", "Opens().environment(\\.level, n)", "Text(\"n\").preference(key: Sum.self, value: n)",
              'Text(show("sums", total, joined))']
    children = [writer.child(names, -1, f'tag + ".{i}"') for i in range(2)]
    more = [writer.content(names, -1, 0, links=writer.stacked) for _ in range(3)]
    buttons = [f'Button("root{i}") {{ {writer.action(names)} }}' for i in range(4)]
    buttons += ['Button("scene") { scene += 1 }', 'Button("level") { n += 1 }', 'Button("store") { o.number += 1 }']
    # Code that knows nothing of the views changes what @AppStorage shows.
    buttons += ['Button("defaults") { UserDefaults.standard.set(UserDefaults.standard.integer(forKey: "number") + 1, forKey: "number") }',
                'Button("forget") { UserDefaults.standard.removeObject(forKey: "text") }']
    body = "\n            ".join([*shared, *children, *more, *buttons])
    body = f"VStack {{\n            {body}\n        }}"
    if writer.stacked:
        body = body.replace("Opens()", "Routes().environment(\\.level, n)\n            Opens()", 1)
        body = f"NavigationStack {{ {body} }}"
    body += "\n        .environment(m)\n        .environmentObject(o)"
    body += "\n        .onPreferenceChange(Sum.self) { total = $0 }\n        .onPreferenceChange(Names.self) { joined = $0 }"
    parts.append("struct Root: View {\n    private let tag = \"r\"\n    " + "\n    ".join(fields)
                 + f"\n    var body: some View {{\n        {body}\n    }}\n}}\n")
    return "\n".join(parts)


def build(path, view="Root"):
    sys.path.insert(0, str(ROOT / "swift-host"))
    args = argparse.Namespace(sources=[path], view=view, swift_version="5", default_isolation="nonisolated", resources=None)
    return runpy.run_path(str(ROOT / "swift-host/run"))["build"](args, eventual=True)[0]


class Live:
    def __init__(self, app, folder, rebuild):
        folder.mkdir(parents=True)
        requests, self.requests = os.pipe()
        self.replies, replies = os.pipe()
        environment = {**os.environ, "HOME": str(folder), **({"VPHONE_REBUILD": "1"} if rebuild else {})}
        self.process = subprocess.Popen([app, "--swift-host-live", str(requests), str(replies), str(os.getpid())], cwd=folder,
                                        env=environment, pass_fds=(requests, replies), stdout=subprocess.DEVNULL,
                                        stderr=subprocess.DEVNULL)
        os.close(requests)
        os.close(replies)
        self.lines = os.fdopen(self.replies, "r")

    def read(self):
        return self.lines.readline()

    def send(self, step):
        os.write(self.requests, (json.dumps(step) + "\n").encode())
        return self.read()

    def ending(self):
        """How the process ended, if it did instead of answering."""
        try:
            return f"exit status {self.process.wait(1)}"
        except subprocess.TimeoutExpired:
            return "still running"

    def close(self):
        os.close(self.requests)
        self.process.kill()
        self.process.wait()
        self.lines.close()


def controls(nodes, disabled=False):
    for node in nodes:
        if node.get("hidden"):
            continue
        for step in node.get("steps", []):
            if step[0] in ("behind", "front"):
                yield from controls(step[2], disabled)
        off = disabled or node.get("disabled", False)
        if "children" in node:
            yield from controls(node["children"], off)
        elif node["kind"] in ("button", "toggle", "field") and not off:
            yield node["kind"], node["title"]


def texts(nodes):
    for node in nodes:
        yield from texts(node["children"]) if "children" in node else [node.get("title", "")]


def play(app, folder, seed, steps, refused):
    """Return the number of screens compared, or raise with the actions that led to different screens.
    A list without swipe actions or moves refuses them, which ends the app. Such lists are added to refused and then left alone."""
    rng = random.Random(seed)
    ours, full = Live(app, folder / "ours", False), Live(app, folder / "full", True)
    done = []
    try:
        a, b = ours.read(), full.read()
        for count in range(steps + 1):
            if a != b or not a:
                raise AssertionError(f"Different screens after {done}"
                                     f"\nskipping: {a[:3000] or ours.ending()}\nrebuilding: {b[:3000] or full.ending()}")
            trace = json.loads(a)
            if trace.get("failure") or not trace["frames"]:
                return count, trace.get("failure")
            found = list(controls(trace["frames"][-1]["tree"]))
            if trace["frames"][-1]["tree"][0].get("presentation") in ("sheet", "dialog"):
                found.append(("button", "vphone.dismiss"))
            titles = [title for _, title in found]
            found = [item for item in found if titles.count(item[1]) == 1]
            if not found or count == steps:
                return count, None
            if rng.random() < 0.1 and any(node["kind"] == "skip" for node in in_front(trace["frames"][-1]["tree"])):
                step = ["scroll", str(rng.choice([-900, -150, 60, 300, 2000]))]
                done.append(step)
                a, b = ours.send(step), full.send(step)
                continue
            rows = [title for title in texts(trace["frames"][-1]["tree"]) if re.search(r"\.\d*s\d+(r\d+)?$", title)
                    and ("swipe", re.sub(r"r\d+$", "", title)) not in refused]
            if rows and rng.random() < 0.3:
                row = rng.choice(rows)
                # Rows of one ForEach differ only in their last number. Any other move is refused.
                list_, number = re.fullmatch(r"(.*s\d+)(r\d+)?", row).groups()
                others = [other for other in rows if number and other != row and re.fullmatch(re.escape(list_) + r"r\d+", other)]
                others = [] if ("move", list_) in refused else others
                step = ["move", row, rng.choice(others)] if others and rng.random() < 0.4 else ["swipe", row, "left"]
                done.append(step)
                x, y = ours.send(step), full.send(step)
                if x != y:
                    a, b = x, y
                    continue
                if json.loads(x).get("failure"):
                    refused.add((step[0], list_))
                    return count + 1, None
                a, b = x, y
                continue
            kind, title = rng.choice(found)
            step = ["enter", title, rng.choice(["x", "yy", ""])] if kind == "field" else ["tap", title]
            done.append(step)
            a, b = ours.send(step), full.send(step)
    finally:
        ours.close()
        full.close()


def in_front(nodes):
    """The nodes of the screen in front, without those behind it."""
    for node in nodes:
        yield node
        yield from in_front(node.get("children", ()))


def check(seed, steps=60, plays=5):
    with tempfile.TemporaryDirectory() as temp:
        path = Path(temp) / "App.swift"
        path.write_text(source(seed))
        app = build(path)
        refused, results = set(), []
        while plays:
            known = len(refused)
            results.append(play(app, Path(temp) / str(len(results)), seed * 1000 + len(results), steps, refused))
            plays -= len(refused) == known
    return sum(count for count, _ in results), [failure for _, failure in results if failure]


def main():
    first, count = int(sys.argv[1]), int(sys.argv[2])
    steps = int(sys.argv[3]) if len(sys.argv) > 3 else 60
    screens = wrong = 0
    for seed in range(first, first + count):
        try:
            compared, failures = check(seed, steps)
            screens += compared
            print(seed, compared, *set(failures), flush=True)
        except (AssertionError, ValueError) as error:
            wrong += 1
            print(f"seed {seed}: {error}", flush=True)
    print(f"{count} apps, {screens} screens compared, {wrong} apps failed")
    return bool(wrong)


if __name__ == "__main__":
    sys.exit(main())
