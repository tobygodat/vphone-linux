"""Load edited function bodies into a running app, and compare its screens with a fresh build of the same source."""

import contextlib
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "swift-host"))

import hot
import one_library

SWIFT = [ROOT / "vphone", "swift"]
SHOP = '''import SwiftUI

@main struct Shop: App {
    var title: String { "Corner shop" }
    var body: some Scene { WindowGroup { Counter(title: title) } }
}

func opening() -> Int { base() + 1 }
private func base() -> Int { 2 }
func size(_ tree: Tree) -> Int {
    var total = 1
    for child in tree.children { total += size(child) }
    return total
}

extension View { func framed() -> some View { self.padding(2) } }

struct Tree { var children: [Tree] = [] }

struct Counter: View {
    let title: String
    @State private var count = opening()
    @State private var note = ""
    @State private var shown = 0
    private func arrival() -> Int { 1 }
    private var total: Int { count * 2 }
    private var heading: some View { Text("Plain heading") }
    private var explicit: some View { return Text("Explicit") }
    private var place: String { "\\(#fileID)" }
    private var item: Item { Item(name: "Tea") }
    private var name: String { item.name + "s" }
    private func label(_ value: Int) -> String { "Total \\(value)" }
    private func label(_ value: String) -> String { "Note \\(value)" }
    static func price<T: CustomStringConvertible>(_ value: T) -> String { "Price \\(value)" }

    var body: some View {
        VStack {
            Text(title)
            heading
            explicit
            Text(name)
            Text(place)
            Text(label(total))
            Text(label(note))
            Text(Self.price(4))
            Text("Size \\(size(Tree(children: [Tree(), Tree(children: [Tree()])])))")
            Button("Add") { count += 1 }
            TextField("Note", text: $note)
            if count >= 0 { Text("Shown \\(shown)").onAppear { shown += arrival() } }
            Row(value: count) { Text("inner \\(count)") }
            Details()
        }.framed()
    }
}
'''
MODEL = '''import SwiftUI

struct Item { var name: String }

struct Row<Value: Equatable, Content: View>: View {
    let value: Value
    @State private var opened = false
    private let content: Content
    init(value: Value, @ViewBuilder content: () -> Content) { self.value = value; self.content = content() }
    private var status: String { opened ? "open" : "closed" }
    var body: some View {
        content
        Text("Row \\(value) \\(status)")
        Button("Toggle row") { opened.toggle() }
    }
}

class Animal { func sound() -> String { "noise" } }
final class Dog: Animal { override func sound() -> String { "woof after " + super.sound() } }
protocol Named { var name: String { get } }
extension Named { func greeting() -> String { "Hello \\(name)" } }
struct Person: Named { let name = "Ada" }

struct Details: View {
    var body: some View {
        Text(Dog().sound())
        Text(Person().greeting())
    }
}
'''
CHOICES = '''import SwiftUI

@main struct Choices: App { var body: some Scene { WindowGroup { Screen() } } }

struct Item: Identifiable { let id: Int }

struct Screen: View {
    @State private var count = 0
    private var limit: Int { 5 }
    private var isShort: Bool { count < limit }
    private var kind: Int { count + 10 }
    private var items: [Item] { [Item(id: 1), Item(id: 2)] }
    private var level: Int { count * 2 }
    private var amount: Int { count + 3 }
    private var caption: String { "Count \\(count)" }

    @ViewBuilder private func extra(for value: Int) -> some View {
        if value < 9 { Row(name: "extra") }
    }

    var body: some View {
        let isWide = count < 20
        Text(caption)
        Button("Add") { count += 1 }
        if isShort { Row(name: "short") } else { Row(name: "short") }
        switch kind {
        case 0..<20: Row(name: "kind")
        default: Row(name: "kind")
        }
        ForEach(items) { item in Row(name: "item\\(item.id)") }
        if isWide { Row(name: "wide") } else { Row(name: "wide") }
        Panel(depth: level, title: caption)
        extra(for: amount)
    }
}

struct Panel: View {
    let depth: Int
    let title: String
    var body: some View {
        Text(title)
        if depth < 9 { Row(name: "panel") } else { Row(name: "panel") }
    }
}

struct Row: View {
    let name: String
    @State private var taps = 0
    var body: some View { Button("\\(name) \\(taps)") { taps += 1 } }
}
'''
REDRAWS = '''import SwiftUI

@main struct Redraws: App { var body: some Scene { WindowGroup { Screen() } } }

struct Item: Equatable {
    let id: Int
    var name: String
    static func == (a: Item, b: Item) -> Bool { a.id == b.id }
}

final class Model: ObservableObject { @Published var taps = 0 }

struct Screen: View {
    private var item: Item { Item(id: 1, name: "Tea") }
    var body: some View {
        Text("Title")
        Fixed()
        Named(item: item)
        MADE
    }
}

struct Fixed: View {
    @State private var taps = 0
    var body: some View {
        Text("Fixed text")
        Button("Fixed \\(taps)") { taps += 1 }
    }
}

struct Named: View {
    let item: Item
    var body: some View { Text(item.name) }
}

struct Holder: View {
    @ObservedObject var model: Model
    var body: some View { Button("Model \\(model.taps)") { model.taps += 1 } }
}
'''
SHARED = '''import SwiftUI

@main struct Shared: App {
    @StateObject private var cart = Cart()
    var body: some Scene { WindowGroup { Screen().environmentObject(cart) } }
}

final class Cart: ObservableObject { @Published var items = 1 }
@Observable final class Settings { var volume = 5 }

private struct LevelKey: EnvironmentKey { static let defaultValue = 0 }
extension EnvironmentValues {
    var level: Int { get { self[LevelKey.self] } set { self[LevelKey.self] = newValue } }
}
struct Total: PreferenceKey {
    static let defaultValue = 0
    static func reduce(value: inout Int, nextValue: () -> Int) { value += nextValue() }
}

struct Screen: View {
    @State private var settings = Settings()
    @State private var count = 0
    @State private var tasks = 0
    @State private var changes = 0
    @State private var total = 0
    private var shownLevel: Int { count + 3 }

    var body: some View {
        Text("Runs \\(tasks) \\(changes) \\(total)")
        Button("Add") { count += 1 }
        Text("Watched").task { tasks += 1 }
        Text("Keyed").task(id: count) { tasks += 10 }
        Text("Changing").onChange(of: count) { changes += 1 }
        VStack {
            ReadsCart()
            ReadsSettings()
            ReadsLevel()
            ReadsStorage()
        }
        .environment(\\.level, shownLevel)
        .environment(settings)
        .onPreferenceChange(Total.self) { total = $0 }
        Counter().modifier(Framed())
    }
}

struct ReadsCart: View {
    @EnvironmentObject private var cart: Cart
    var body: some View { Button("Cart \\(cart.items)") { cart.items += 1 } }
}
struct ReadsSettings: View {
    @Environment(Settings.self) private var settings
    var body: some View { Button("Volume \\(settings.volume)") { settings.volume += 1 } }
}
struct ReadsLevel: View {
    @Environment(\\.level) private var level
    var body: some View { Text("Level \\(level)").preference(key: Total.self, value: 7) }
}
struct ReadsStorage: View {
    @AppStorage("saved") private var saved = 2
    var body: some View { Button("Saved \\(saved)") { saved += 1 } }
}
struct Counter: View {
    @State private var taps = 0
    var body: some View { Button("Counter \\(taps)") { taps += 1 } }
}
struct Framed: ViewModifier {
    @State private var marks = 0
    func body(content: Content) -> some View {
        Text("Frame")
        content
        Button("Mark \\(marks)") { marks += 1 }
    }
}
'''
SHARED_STEPS = [["tap", name] for name in ["Add", "Cart 1", "Volume 5", "Saved 2", "Counter 0", "Mark 0"]]
# Each edit must show in the running app, with all values kept and no action run again.
SHARED_PATCHED = {
    "environment object": ('"Cart \\(', '"Basket \\('),
    "observable from the environment": ('"Volume \\(', '"Loudness \\('),
    "environment value": ('"Level \\(', '"Depth \\('),
    "app storage": ('"Saved \\(', '"Stored \\('),
    "value passed down": ("count + 3", "count + 30"),
    "text beside actions": ('"Runs \\(', '"Ran \\('),
    "action for the next change": ("changes += 1", "changes += 100"),
    "view modifier": ('Text("Frame")', 'Text("Edge").bold()'),
}
SHARED_REBUILT = {
    "task": ("tasks += 1 }", "tasks += 2 }", "changes an action such as onAppear"),
    "task ID": ("task(id: count)", "task(id: count + 1)", "changes an action such as onAppear"),
    "watched value": ("onChange(of: count)", "onChange(of: count + 1)", "would run an action again"),
    "preference": ("value: 7", "value: 8", "would run an action again"),
    "preference action": ("total = $0", "total = $0 + 1", "changes an action such as onAppear"),
    "content of a view modifier": ("        content\n", "        if marks < 9 { content }\n", "moves a child view that may have its own state"),
    "view modifier removed": (".modifier(Framed())", "", "moves a child view that may have its own state"),
    "new identity": ("Counter().modifier", "Counter().id(count).modifier", "moves a child view that may have its own state"),
    "new environment around state": ("Counter().modifier", "Counter().environment(\\.level, 1).modifier", "moves a child view that may have its own state"),
    "first Markdown in a literal": ('"Level \\(', '"**Level** \\(', "a part of the host that this app was built without"),
    "new model passed down": (".environment(settings)", ".environment(Settings())", "got a new model object"),
}
# Each edit changes which child views exist without touching the condition. A patch would reset what the user tapped.
DECIDERS = {
    "condition": ("Bool { count < limit }", "Bool { count > limit }", "Screen.isShort"),
    "condition through another helper": ("Int { 5 }", "Int { 0 }", "Screen.limit"),
    "switch": ("Int { count + 10 }", "Int { count + 30 }", "Screen.kind"),
    "rows": ("[Item(id: 1), Item(id: 2)]", "[Item(id: 3), Item(id: 4)]", "Screen.items"),
    "local constant": ("let isWide = count < 20", "let isWide = count > 20", "Screen.body"),
    "value given to a child view": ("Int { count * 2 }", "Int { count + 20 }", "Screen.level"),
    "argument of a child view": ("depth: level", "depth: level + 20", "Screen.body"),
    "value given to a function": ("Int { count + 3 }", "Int { count + 30 }", "Screen.amount"),
}
PRESENTED = '''import SwiftUI

@main struct Presented: App { var body: some Scene { WindowGroup { Screen() } } }

struct Screen: View {
    @State private var shown = false
    @State private var other = false
    @State private var asks = false
    @State private var count = 0
    private var heading: String { "Sheet" }
    private var question: String { "Sure?" }
    private var isAllowed: Bool { count >= 0 }

    var body: some View {
        Text("Behind \\(count)")
        Button("Open") { shown = true }
            .sheet(isPresented: $shown, onDismiss: { count += 1 }) {
                Text(heading)
                if isAllowed { Counter() }
                Button("Ask") { asks = true }
                    .alert(question, isPresented: $asks) {
                        Button("Yes") { count += 10 }
                        Button("No", role: .cancel) {}
                    }
            }
    }
}

struct Counter: View {
    @State private var taps = 0
    var body: some View { Button("Counter \\(taps)") { taps += 1 } }
}
'''
# Edits while the sheet is open, and the steps to try afterwards.
PRESENTED_PATCHED = {
    "text on the sheet": ('"Sheet"', '"Page"'),
    "text behind the sheet": ('"Behind ', '"Below '),
    "alert title": ('"Sure?"', '"Certain?"'),
    "alert action": ("count += 10", "count += 100"),
    "child view": ('"Counter ', '"Clicks '),
}
# Without a rebuild, the counter on the sheet would start again or the sheet would be another one.
PRESENTED_REBUILT = {
    "child on the sheet moves": ("Text(heading)\n", "", "moves a child view that may have its own state"),
    "condition on the sheet": ("Bool { count >= 0 }", "Bool { count > 0 }", "decides which child views exist"),
    "other kind of screen": (".sheet(", ".fullScreenCover(", "moves a child view that may have its own state"),
    "action after the sheet": ("count += 1 }", "count += 2 }", "moves a child view that may have its own state"),
    "other binding": ("$shown", "$other", "moves a child view that may have its own state"),
    "sheet on another view": ("            .sheet(", "            .padding().id(1).sheet(", "moves a child view that may have its own state"),
}
BARRED = '''import SwiftUI

@main struct Barred: App { var body: some Scene { WindowGroup { Screen() } } }

struct Screen: View {
    @State private var tab = "home"
    @State private var count = 0
    private var heading: String { "Bars" }
    private var isAllowed: Bool { count >= 0 }

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack {
                VStack {
                    Text("Sum \\(count)")
                    if isAllowed { Counter() }
                }
                .navigationTitle(heading)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) { Button("Add") { count += 1 } }
                    ToolbarItem(placement: .bottomBar) { Text("Below") }
                }
            }
            .tabItem { Text("Home") }.tag("home")
            Counter().tabItem { Text("Other") }.tag("other")
        }
    }
}

struct Counter: View {
    @State private var taps = 0
    var body: some View { Button("Counter \\(taps)") { taps += 1 } }
}
'''
# Each edit loads into the running app or rebuilds it. Both must show what a fresh build shows.
BARRED_EDITS = {
    "title": ('"Bars"', '"Rods"', "patched"),
    "child view": ('"Counter ', '"Clicks ', "patched"),
    "action of an item": ("count += 1 }", "count += 5 }", None),
    "text of an item": ('"Below"', '"Under"', None),
    "name of a tab": ('"Home"', '"House"', None),
    "tag of a tab": ('.tag("other")', '.tag("another")', None),
    "placement": (".topBarTrailing", ".topBarLeading", None),
    "item goes away": ('                    ToolbarItem(placement: .bottomBar) { Text("Below") }\n', "", None),
    "tab goes away": ('            Counter().tabItem { Text("Other") }.tag("other")\n', "", "restarted"),
    "other tab content": ('Counter().tabItem', 'Text("New").tabItem', "restarted"),
    "condition of a child": ("Bool { count >= 0 }", "Bool { count > 0 }", "restarted"),
}
ROUTED = '''import SwiftUI

@main struct Routed: App { var body: some Scene { WindowGroup { Screen() } } }

struct Screen: View {
    @State private var path: [Int] = []
    @State private var helps = false
    var body: some View {
        NavigationStack(path: $path) {
            VStack {
                Button("Open") { path = [1, 2] }
                Button("Help") { helps = true }
                NavigationLink("One", value: 1)
            }
            .navigationTitle("Start")
            .navigationDestination(for: Int.self) { Page(number: $0) }
            .navigationDestination(isPresented: $helps) { Text("Help page") }
        }
    }
}

struct Page: View {
    let number: Int
    @State private var taps = 0
    var body: some View {
        Text("Page \\(number)")
        Button("Counter \\(taps)") { taps += 1 }
    }
}
'''
ROUTED_EDITS = {
    "page": ('"Page ', '"Sheet ', "patched"),
    "title": ('"Start"', '"Begin"', None),
    "destination": ("Page(number: $0)", "Page(number: $0 * 10)", None),
    "other destination": ("Page(number: $0)", 'Text("Plain \\($0)")', "restarted"),
    "value of the path": ("path = [1, 2]", "path = [1, 3]", None),
    "destination goes away": ("            .navigationDestination(isPresented: $helps) { Text(\"Help page\") }\n", "", None),
}
EDITED = '''import SwiftUI

@main struct Edited: App { var body: some Scene { WindowGroup { Screen() } } }

struct Screen: View {
    @State private var names = ["Ada", "Bo"]
    @State private var picked = Set<String>()
    var body: some View {
        NavigationStack {
            List(selection: $picked) {
                Text("Picked \\(picked.count)")
                ForEach(names, id: \\.self) { Row(name: $0) }.onDelete { names.remove(atOffsets: $0) }
                Mode()
            }.toolbar { EditButton() }
        }
    }
}

struct Row: View {
    let name: String
    var body: some View { Text("Row \\(name)") }
}

struct Mode: View {
    @Environment(\\.editMode) private var mode
    var body: some View { Text("Mode \\(mode?.wrappedValue.isEditing == true)") }
}
'''
EDITED_EDITS = {
    "row": ('"Row ', '"Line ', "patched"),
    "mode": ('"Mode ', '"State ', "patched"),
    "delete goes away": (".onDelete { names.remove(atOffsets: $0) }", "", None),
    "selection goes away": ("List(selection: $picked)", "List", None),
    "button goes away": (".toolbar { EditButton() }", "", None),
}
LABELED = '''import SwiftUI

@main struct Labeled: App { var body: some Scene { WindowGroup { Screen() } } }

struct Swapped: LabelStyle {
    func makeBody(configuration: Configuration) -> some View { HStack { configuration.title; configuration.icon } }
}

struct Screen: View {
    private var plain: some View { Label("Plain", systemImage: "star") }
    var body: some View {
        VStack {
            plain
            Label("Styled", systemImage: "bell").labelStyle(Swapped())
            Label { Counter() } icon: { Text("Mark") }.labelStyle(Swapped())
        }
    }
}

struct Counter: View {
    @State private var taps = 0
    var body: some View { Button("Counter \\(taps)") { taps += 1 } }
}
'''
# As above, for labels. The counter in a title must keep its count or the app must start again.
LABELED_EDITS = {
    "title": ('"Plain"', '"Simple"'),
    "symbol": ('"star"', '"heart"'),
    "rich title": ('Label("Plain", systemImage: "star")', 'Label { Text("Rich"); Text("Two") } icon: { Circle() }'),
    "style added": ('systemImage: "star")', 'systemImage: "star").labelStyle(.iconOnly)'),
    "style of a view without state": ('"bell").labelStyle(Swapped())', '"bell").labelStyle(.titleOnly)'),
    "style of a child with state": ('Text("Mark") }.labelStyle(Swapped())', 'Text("Mark") }.labelStyle(.titleOnly)'),
    "style of a child with state goes away": ('Text("Mark") }.labelStyle(Swapped())', 'Text("Mark") }'),
    "body of a style": ("configuration.title; configuration.icon", "configuration.icon; configuration.title"),
    "body of a style shows less": ("configuration.title; configuration.icon", "configuration.icon"),
    "icon beside a child with state": ('Text("Mark")', 'Text("Sign")'),
}
TOGGLED = '''import SwiftUI

@main struct Toggled: App { var body: some Scene { WindowGroup { Screen() } } }

struct Ticks: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { HStack { configuration.label; Text(configuration.isOn ? "yes" : "no") } }
}

struct Screen: View {
    @State private var on = true
    var body: some View {
        VStack {
            Toggle("Plain", isOn: $on)
            Toggle("Styled", isOn: $on).toggleStyle(Ticks())
            Toggle(isOn: $on) { Counter() }.toggleStyle(Ticks())
        }
    }
}

struct Counter: View {
    @State private var taps = 0
    var body: some View { Button("Counter \\(taps)") { taps += 1 } }
}
'''
TOGGLED_EDITS = {
    "style added": ('Toggle("Plain", isOn: $on)', 'Toggle("Plain", isOn: $on).toggleStyle(.button)'),
    "own style added": ('Toggle("Plain", isOn: $on)', 'Toggle("Plain", isOn: $on).toggleStyle(Ticks())'),
    "style of a view without state": ('Toggle("Styled", isOn: $on).toggleStyle(Ticks())', 'Toggle("Styled", isOn: $on).toggleStyle(.switch)'),
    "style goes away": ('Toggle("Styled", isOn: $on).toggleStyle(Ticks())', 'Toggle("Styled", isOn: $on)'),
    "body of a style": ('configuration.label; Text(configuration.isOn ? "yes" : "no")', 'Text(configuration.isOn ? "on" : "off"); configuration.label'),
    "style shows no label": ('configuration.label; Text', 'Text'),
}
GAUGED = '''import SwiftUI

@main struct Gauged: App { var body: some Scene { WindowGroup { Screen() } } }

struct Bars: GaugeStyle {
    func makeBody(configuration: Configuration) -> some View { HStack { configuration.label; Text("at \\(configuration.value)") } }
}

struct Screen: View {
    var body: some View {
        VStack {
            Gauge(value: 0.5) { Text("Plain") }
            Gauge(value: 3, in: 0...4) { Text("Styled") }.gaugeStyle(Bars())
            Counter()
        }
    }
}

struct Counter: View {
    @State private var taps = 0
    var body: some View { Button("Counter \\(taps)") { taps += 1 } }
}
'''
GAUGED_EDITS = {
    "value": ("value: 0.5", "value: 0.75"),
    "range": ("in: 0...4", "in: 0...6"),
    "label added": ('{ Text("Plain") }', '{ Text("Plain") } currentValueLabel: { Text("half") }'),
    "style added": ('{ Text("Plain") }', '{ Text("Plain") }.gaugeStyle(.accessoryCircular)'),
    "own style goes away": (".gaugeStyle(Bars())", ""),
    "body of a style": ('configuration.label; Text("at', 'Text("now'),
    "gradient": ('{ Text("Plain") }', '{ Text("Plain") }.tint(Gradient(colors: [.green, .red]))'),
}
PAGED = '''import SwiftUI

@main struct Paged: App { var body: some Scene { WindowGroup { Screen() } } }

struct Screen: View {
    @State private var page = 1
    @State private var size = 1

    var body: some View {
        VStack {
            Text("Page \\(page)")
            Picker("Size", selection: $size) { Text("Small").tag(1); Text("Large").tag(2) }.pickerStyle(.segmented)
            TabView(selection: $page) {
                Counter().tag(1)
                Text("Second").tag(2)
            }.tabViewStyle(.page)
        }
    }
}

struct Counter: View {
    @State private var taps = 0
    var body: some View { Button("Counter \\(taps)") { taps += 1 } }
}
'''
PAGED_EDITS = {
    "text": ('"Page ', '"At ', "patched"),
    "option": ('"Large"', '"Big"', None),
    "menu": (".pickerStyle(.segmented)", ".pickerStyle(.menu)", None),
    "wheel": (".pickerStyle(.segmented)", ".pickerStyle(.wheel)", None),
    "no style": (".pickerStyle(.segmented)", "", None),
    "no dots": (".tabViewStyle(.page)", ".tabViewStyle(.page(indexDisplayMode: .never))", None),
    "tabs": (".tabViewStyle(.page)", "", None),
    "page goes away": ("                Counter().tag(1)\n", "", "restarted"),
    "new page": ("                Counter().tag(1)\n", '                Text("Zero").tag(0)\n                Counter().tag(1)\n', None),
}
KEPT = (".padding().padding(.top, 4).frame(height: 90).frame(maxWidth: .infinity).font(.body).bold().foregroundStyle(.red)"
        ".background(Color.blue).background(.green).border(.red).cornerRadius(4).tint(.red).fixedSize()"
        ".aspectRatio(contentMode: .fit).scaledToFit().ignoresSafeArea().buttonStyle(.bordered)"
        ".layoutPriority(1).accessibilityElement().border(Color.red, width: 2).opacity(0.9).shadow(radius: 2).offset(x: 1)"
        ".scaleEffect(0.9).rotationEffect(.degrees(3)).clipShape(Circle()).clipped().zIndex(1).blur(radius: 1).position(x: 9)")
ROW = '            Row(value: count) { Text("inner \\(count)") }'
BEFORE = [["tap", "Add"], ["enter", "Note", "kept"], ["tap", "Toggle row"]]
AFTER = [["tap", "Add"], ["tap", "Toggle row"], ["enter", "Note", "later"]]

# Each edit must be patched. Every later screen must equal the screen of a fresh build.
PATCHED = {
    "text and layout": [("Shop.swift", 'Text(name)', 'HStack { Text(name).bold(); Text("new") }')],
    "view added below children with state": [("Shop.swift", "            Details()\n", "            Details()\n            Text(name)\n")],
    "views removed from a leaf view": [("Model.swift", "        Text(Dog().sound())\n", "")],
    "private property": [("Shop.swift", "count * 2", "count * 10")],
    "opaque type changes": [("Shop.swift", 'Text("Plain heading")', 'VStack { Text("Big"); Text("heading") }.padding()')],
    "same name elsewhere": [("Shop.swift", 'item.name + "s"', 'item.name + "!"')],
    "generic static function": [("Shop.swift", '"Price \\(value)"', '"Cost \\(value)"')],
    "generic view": [("Model.swift", '"Row \\(value) \\(status)"', '"\\(status) row \\(value)"')],
    "private member of a generic view": [("Model.swift", '"open"', '"wide open"')],
    "class method and super": [("Model.swift", '"noise"', '"sound"'), ("Model.swift", '"woof after "', '"bark after "')],
    "protocol extension": [("Model.swift", '"Hello \\(name)"', '"Hi \\(name)"')],
    "two files": [("Shop.swift", "count * 2", "count * 3"), ("Model.swift", '"Hello \\(name)"', '"Hey \\(name)"')],
    "modifiers, a ZStack and a ScrollView around a child with state": [("Shop.swift", ROW, "ScrollView { ZStack { " + ROW.strip() + KEPT + " } }")],
    "button action": [("Shop.swift", "count += 1", "count += 5")],
    "label of a button": [("Shop.swift", 'Text(name)', 'Button { count += 3 } label: { VStack { Text(name); Text("low") } }')],
    "tap on a stack": [("Shop.swift", 'Text(name)', 'VStack { Text(name); Button("In") {} }.onTapGesture { count += 4 }')],
}

# A patch of these would show a wrong screen, crash, or miss the edit. Each must rebuild and say why.
REBUILT = {
    "stored property": ("    @State private var note", "    @State private var extra = 1\n    @State private var note",
                        "changed outside a function"),
    "initial value": ('note = ""', 'note = "x"', "changed outside a function"),
    "changed type": ("private var heading: some View", "private var heading: Text", "changed outside a function"),
    "signature": ("private func label(_ value: Int)", "private func label(_ value: Int, _ more: Int = 0)",
                  "changed outside a function"),
    "new function": ("struct Tree {", "func extra() {}\nstruct Tree {", "changed outside a function"),
    "import": ("import SwiftUI\n", "import SwiftUI\nimport Foundation\n", "changed outside a function"),
    "calls itself": ("var total = 1", "var total = 10", "Shop.swift: size(_:) may call itself"),
    "explicit return": ('return Text("Explicit")', 'return Text("Explicit").bold()', "explicit return"),
    "macro": ('"\\(#fileID)"', '"in \\(#fileID)"', "Shop.swift: Counter.place uses #fileID"),
    "overload": ('"Total \\(value)"', '"Sum \\(value)"', "has overloads"),
    "first state": ("base() + 1", "base() + 5", "opening() may have been used to create the app's first state"),
    "first state, indirectly": ("Int { 2 }", "Int { 7 }", "base() may have been used"),
    "action that ran": ("shown += arrival()", "shown += 2", "changes an action such as onAppear"),
    "condition of a child with an action": ("if count >= 0", "if count > 0", "moves a child view that may have its own state"),
    "child gets onDisappear": ("            Text(name)\n", "            Text(name).onDisappear { count += 1 }\n",
                               "moves a child view that may have its own state"),
    "used by an action that ran": ("Int { 1 }", "Int { 3 }", "arrival() may have been used"),
    "app": ('"Corner shop"', '"Night shop"', "Shop.title runs only when the app starts"),
    # Without a rebuild, the row would quietly go back to "closed".
    "child with state moves": ("            Text(name)\n", "", "moves a child view that may have its own state"),
    "child with state in a condition": ("            Row(value: count) { Text(\"inner \\(count)\") }",
                                        "            if count > 0 { Row(value: count) { Text(\"inner \\(count)\") } }",
                                        "moves a child view that may have its own state"),
    "child with state gets a background view": (ROW, ROW + ".background(Circle())", "moves a child view that may have its own state"),
    "child with state gets a style behind it": (ROW, ROW + ".background(.tint)", "moves a child view that may have its own state"),
    "child with state gets a styled border": (ROW, ROW + ".border(.tint)", "moves a child view that may have its own state"),
    "child with state is disabled": (ROW, ROW + ".disabled(false)", "moves a child view that may have its own state"),
    "child with state gets an overlay": (ROW, ROW + ".overlay { Circle() }", "moves a child view that may have its own state"),
    "child with state ignores a safe area": (ROW, ROW + ".ignoresSafeArea(.container)", "moves a child view that may have its own state"),
    "child with state gets a toolbar": (ROW, ROW + ".toolbar { Button(\"More\") {} }", "moves a child view that may have its own state"),
    "child with state gets an optional color": (ROW, ROW + ".foregroundColor(.red)", "moves a child view that may have its own state"),
    "modifier of the app": ("{ self.padding(2) }", "{ HStack { self.padding(2); Text(\"side\") } }",
                            "framed() may move the state of a view it is used on"),
    "local type": ('{ item.name + "s" }', '{ struct S { let t = "Milk" }; return S().t }', "declares a type inside"),
    "needs a missing name": ("count * 2", "count * 2 + missing", None),
}


class WithoutTheLibraryTests(unittest.TestCase):
    def test_the_app_gets_its_own_copy(self):
        for error in (one_library.Unavailable("no linker"), one_library.Unlinked("missing name")):
            with self.subTest(error):
                asked = []

                def build(args, runner, *, pooled=False):
                    asked.append(pooled)
                    if pooled:
                        raise error
                    return args.sources

                session = hot.Hot(None, build)
                with contextlib.redirect_stderr(io.StringIO()) as printed:
                    self.assertEqual([session.make({"sources": n}) for n in (1, 2)], [1, 2])
                self.assertEqual(asked, [True, False, False])
                self.assertEqual(printed.getvalue().count("\n"), 1)
                self.assertIn(str(error), printed.getvalue())

    def test_an_error_in_the_app_is_not_built_twice(self):
        def build(args, runner, *, pooled=False):
            self.assertTrue(pooled)
            raise ValueError("App.swift:1:1: error: missing")

        with self.assertRaisesRegex(ValueError, "missing"):
            hot.Hot(None, build).make({})


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class HotTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)
        cls.env = dict(os.environ, XDG_CACHE_HOME=str(cls.base / "cache"))

    def setUp(self):
        self.work = self.base / self._testMethodName
        self.work.mkdir()

    def write(self, edits=(), folder="app"):
        app = self.work / folder
        app.mkdir(exist_ok=True)
        texts = {"Shop.swift": SHOP, "Model.swift": MODEL}
        for file, old, new in edits:
            self.assertEqual(texts[file].count(old), 1, old)
            texts[file] = texts[file].replace(old, new)
        for file, text in texts.items():
            (app / file).write_text(text)
        return sorted(app.glob("*.swift"))

    def start(self, sources, *options):
        process = subprocess.Popen([*SWIFT, "explore", "--live", *options, *sources], env=self.env, text=True,
                                   stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)

        def finish():
            process.kill()
            process.communicate()

        self.addCleanup(finish)
        return process, json.loads(process.stdout.readline())

    def send(self, process, *step):
        process.stdin.write(json.dumps(step) + "\n")
        process.stdin.flush()
        return json.loads(process.stdout.readline())

    def finish(self, process, status=0):
        output, errors = process.communicate(timeout=60)
        self.assertEqual(process.returncode, status, output + errors)
        return [json.loads(line) for line in output.splitlines()]

    def fresh(self, edits, steps):
        process, first = self.start(self.write(edits, "fresh"))
        screens = [first["items"], *(self.send(process, *step)["items"] for step in steps)]
        self.finish(process)
        return screens

    def test_patched_screens_match_a_fresh_build(self):
        process, _ = self.start(self.write(), "--hot")
        for name, edits in PATCHED.items():
            with self.subTest(name):
                self.write(edits)
                reply = self.send(process, "reload")
                self.assertEqual((reply["reload"], reply["step"]), ("patched", 0), reply)
                self.assertEqual(reply["items"], self.fresh(edits, [])[0])
        # The last of twelve patches over each other, then real use.
        screens = [self.send(process, *step)["items"] for step in BEFORE + AFTER]
        self.assertEqual(screens, self.fresh(edits, BEFORE + AFTER)[1:])
        self.write()
        self.send(process, "reload")
        self.finish(process)

    def test_state_survives_patches(self):
        process, _ = self.start(self.write(), "--hot")
        for step in BEFORE:
            self.send(process, *step)
        edits = PATCHED["modifiers, a ZStack and a ScrollView around a child with state"] + PATCHED["two files"] + PATCHED["opaque type changes"] + PATCHED["private member of a generic view"]
        for i in range(1, len(edits) + 1):
            self.write(edits[:i])
            reply = self.send(process, "reload")
            self.assertEqual((reply["reload"], reply["step"]), ("patched", len(BEFORE)), reply)
        expected = self.fresh(edits, BEFORE + AFTER)
        self.assertEqual(reply["items"], expected[len(BEFORE)])
        self.assertIn("Row 4 wide open", [item["title"] for item in reply["items"]])
        screens = [self.send(process, *step)["items"] for step in AFTER]
        self.assertEqual(screens, expected[len(BEFORE) + 1:])
        self.finish(process)

    def test_helpers_that_decide_which_children_exist_rebuild(self):
        app = self.work / "Choices.swift"
        app.write_text(CHOICES)
        process, first = self.start([app], "--hot")
        rows = [["tap", item["title"]] for item in first["items"] if item["title"].endswith(" 0") and item["kind"] == "button"]
        self.finish(process)
        steps = [["tap", "Add"], *rows]
        for name, (old, new, member) in DECIDERS.items():
            with self.subTest(name):
                self.assertEqual(CHOICES.count(old), 1)
                process, _ = self.start([app], "--hot")
                for step in steps:
                    self.send(process, *step)
                app.write_text(CHOICES.replace(old, new))
                reply = self.send(process, "reload")
                self.assertEqual(reply["reload"], "restarted", [item["title"] for item in reply["items"]])
                self.assertIn(f"Choices.swift: {member} decides which child views exist", reply["reason"])
                self.finish(process)
                app.write_text(CHOICES)
        process, _ = self.start([app], "--hot")
        for step in steps:
            before = self.send(process, *step)
        app.write_text(CHOICES.replace('"Count ', '"Total '))
        reply = self.send(process, "reload")
        self.assertEqual(reply["reload"], "patched", reply)
        self.assertEqual([item["title"].replace("Total", "Count") for item in reply["items"]], [item["title"] for item in before["items"]])
        self.finish(process)

    def test_edits_in_lists(self):
        """State in a section's header, rows and footer is apart, although their closures belong to one call."""
        source = """import SwiftUI
            struct Count: View { @State private var n = 0; var body: some View { Button("Count \\(n)") { n += 1 } } }
            struct Desk: View {
                @State private var log = "none"
                @State private var names = ["Ada", "Bo"]
                var body: some View {
                    List {
                        Section { Count() } header: { Text("Head") } footer: { Text("Foot") }
                        ForEach(names, id: \\.self) { Text($0).swipeActions { Button("Pin") { log = "pin" } } }.onDelete { _ in names.removeLast() }
                        Text("Log \\(log)")
                    }
                    .listStyle(.plain)
                }
            }
            @main struct Main: App { var body: some Scene { WindowGroup { Desk() } } }
            """
        app = self.work / "Desk.swift"
        steps = [["tap", "Count 0"], ["swipe", "Ada", "left"]]
        for name, old, new, after, expected in (
            ("text", '"Log ', '"Note ', [["tap", "Pin"]], "Note pin"),
            ("swipe action", 'log = "pin"', 'log = "pinned"', [["tap", "Pin"]], "Log pinned"),
            ("into the header", '{ Count() } header: { Text("Head") }', '{ Text("Head") } header: { Count() }', [], None),
            ("into the footer", '{ Count() } header: { Text("Head") } footer: { Text("Foot") }',
             '{ Text("Foot") } header: { Text("Head") } footer: { Count() }', [], None),
        ):
            with self.subTest(name):
                self.assertEqual(source.count(old), 1)
                app.write_text(source)
                process, _ = self.start([app], "--hot")
                for step in steps:
                    self.send(process, *step)
                app.write_text(source.replace(old, new))
                reply = self.send(process, "reload")
                self.assertEqual(reply["reload"], "patched" if expected else "restarted", reply)
                titles = [item["title"] for item in reply["items"]]
                self.assertIn("Count 1" if expected else "Count 0", titles)
                for step in after:
                    titles = [item["title"] for item in self.send(process, *step)["items"]]
                if expected:
                    self.assertIn(expected, titles)
                self.finish(process)

    def test_edits_to_rows_out_of_view(self):
        """A patch reaches the rows built after it, and what is scrolled away keeps its state."""
        for holder in ("List {", "ScrollView { LazyVStack {"):
            source = f"""import SwiftUI
                struct Line: View {{ let id: Int; @State private var n = 0; var body: some View {{ Button("Row \\(id) \\(n)") {{ n += 1 }}.frame(height: 60) }} }}
                struct Desk: View {{
                    var body: some View {{ {holder} ForEach(0..<90, id: \\.self) {{ Line(id: $0) }} }} {"}" * (holder.count("{") - 1)} }}
                }}
                @main struct Main: App {{ var body: some Scene {{ WindowGroup {{ Desk() }} }} }}
                """
            app = self.work / "Desk.swift"
            for name, old, new, result in (
                ("text", '"Row ', '"Line ', "patched"), ("action", "n += 1", "n += 10", "patched"), ("count", "0..<90", "0..<80", "restarted"),
            ):
                with self.subTest(name, holder=holder):
                    app.write_text(source)
                    process, _ = self.start([app], "--hot")
                    for step in (["tap", "Row 1 0"], ["scroll", "Row 60 0"], ["tap", "Row 60 0"]):
                        self.send(process, *step)
                    app.write_text(source.replace(old, new))
                    reply = self.send(process, "reload")
                    self.assertEqual(reply["reload"], result, reply)
                    if result == "restarted":
                        self.finish(process)
                        continue
                    word = "Line" if name == "text" else "Row"
                    self.assertIn(f"{word} 60 1", [item["title"] for item in reply["items"]])
                    items = self.send(process, "tap", f"{word} 60 1")["items"]
                    self.assertIn(f"{word} 60 {11 if name == 'action' else 2}", [item["title"] for item in items])
                    items = self.send(process, "scroll", f"{word} 1 1")["items"]
                    self.assertIn(f"{word} 1 1", [item["title"] for item in items])
                    self.finish(process)

    def test_views_with_unchanged_inputs_show_the_new_code(self):
        app = self.work / "Redraws.swift"
        app.write_text(base := REDRAWS.replace("MADE", ""))
        process, _ = self.start([app], "--hot")
        self.send(process, "tap", "Fixed 0")
        for old, new in [('"Fixed text"', '"New text"'), ('name: "Tea"', 'name: "Water"'), ('name: "Water"', 'name: "Milk"')]:
            app.write_text(base := base.replace(old, new))
            reply = self.send(process, "reload")
            self.assertEqual(reply["reload"], "patched", reply)
        titles = ["Title", "New text", "Fixed 1", "Milk"]
        self.assertEqual([item["title"] for item in reply["items"]], titles)
        self.assertEqual([item["title"] for item in self.send(process, "tap", "Fixed 1")["items"]],
                         ["Title", "New text", "Fixed 2", "Milk"])
        self.finish(process)

    def test_a_patch_can_use_host_code_that_the_app_did_not_use(self):
        app = self.work / "Redraws.swift"
        app.write_text(base := REDRAWS.replace("MADE", ""))
        process, _ = self.start([app], "--hot")
        app.write_text(base.replace('Text("Fixed text")', """ScrollView {
            Toggle("New toggle", isOn: .constant(true)).rotationEffect(.degrees(5))
            Capsule().fill(AngularGradient(colors: [.red, .blue], center: .center))
            Path { $0.addArc(center: .zero, radius: 9, startAngle: .zero, endAngle: .degrees(90), clockwise: false) }.stroke(.red)
        }"""))
        reply = self.send(process, "reload")
        self.assertEqual(reply["reload"], "patched", reply)
        self.assertEqual(reply["items"], self.fresh_screen(app))
        self.assertIn("New toggle", [item["title"] for item in reply["items"]])
        self.finish(process)

    def fresh_screen(self, app):
        process, first = self.start([app])
        self.finish(process)
        return first["items"]

    def test_a_model_made_by_a_parent_is_not_lost_silently(self):
        app = self.work / "Redraws.swift"
        app.write_text(base := REDRAWS.replace("MADE", "Holder(model: Model())"))
        process, _ = self.start([app], "--hot")
        reply = self.send(process, "tap", "Model 0")
        self.assertIn("Model 1", [item["title"] for item in reply["items"]])
        app.write_text(base.replace('"Title"', '"New title"'))
        reply = self.send(process, "reload")
        self.assertEqual(reply["reload"], "restarted", reply)
        self.assertIn("Holder got a new model object", reply["reason"])
        self.finish(process)

    def test_patches_reach_shared_values_and_run_no_action_again(self):
        app = self.work / "Shared.swift"
        app.write_text(text := SHARED)
        process, first = self.start([app], "--hot")
        self.assertIn("Runs 11 0 7", [item["title"] for item in first["items"]])
        for step in SHARED_STEPS:
            before = self.send(process, *step)
        self.assertIn("Runs 21 1 7", [item["title"] for item in before["items"]])
        for name, (old, new) in SHARED_PATCHED.items():
            with self.subTest(name):
                self.assertEqual(text.count(old), 1)
                app.write_text(text := text.replace(old, new))
                reply = self.send(process, "reload")
                self.assertEqual(reply["reload"], "patched", reply)
        titles = [item["title"] for item in reply["items"]]
        self.assertEqual([title for title in titles if title.startswith(("Ran", "Basket", "Loud", "Depth", "Stored", "Counter", "Mark", "Edge"))],
                         ["Ran 21 1 7", "Basket 2", "Loudness 6", "Depth 31", "Stored 3", "Edge", "Counter 1", "Mark 1"])
        reply = self.send(process, "tap", "Add")
        self.assertIn("Ran 31 101 7", [item["title"] for item in reply["items"]])
        self.finish(process)

    def test_edits_of_shared_values_that_a_patch_would_get_wrong_rebuild(self):
        app = self.work / "Shared.swift"
        for name, (old, new, reason) in SHARED_REBUILT.items():
            with self.subTest(name):
                self.assertEqual(SHARED.count(old), 1)
                app.write_text(SHARED)
                process, _ = self.start([app], "--hot")
                for step in SHARED_STEPS:
                    self.send(process, *step)
                app.write_text(SHARED.replace(old, new))
                reply = self.send(process, "reload")
                self.assertEqual(reply["reload"], "restarted", [item["title"] for item in reply["items"]])
                self.assertIn(reason, reply["reason"])
                self.assertEqual(reply["items"], self.fresh_screen(app))
                self.finish(process)

    def test_edits_while_a_sheet_or_an_alert_is_open(self):
        app, other = self.work / "Presented.swift", self.work / "fresh" / "Presented.swift"
        other.parent.mkdir()
        opened = [["tap", "Open"], ["tap", "Counter 0"]]
        for name, (old, new) in PRESENTED_PATCHED.items():
            for steps in (opened, [*opened, ["tap", "Ask"]]):
                with self.subTest(name, steps=len(steps)):
                    self.assertEqual(PRESENTED.count(old), 1)
                    app.write_text(PRESENTED)
                    process, _ = self.start([app], "--hot")
                    for step in steps:
                        self.send(process, *step)
                    app.write_text(text := PRESENTED.replace(old, new))
                    reply = self.send(process, "reload")
                    self.assertEqual((reply["reload"], reply["step"]), ("patched", len(steps)), reply)
                    after = [*([] if len(steps) == 2 else [["tap", "Yes"]]), ["tap", "vphone.dismiss"], ["tap", "Open"]]
                    screens = [reply["items"], *(self.send(process, *step)["items"] for step in after)]
                    self.finish(process)
                    other.write_text(text)
                    process, _ = self.start([other])
                    title = "Clicks 0" if name == "child view" else "Counter 0"
                    fresh = [self.send(process, *(["tap", title] if step == opened[1] else step))["items"] for step in [*steps, *after]]
                    self.finish(process)
                    self.assertEqual(screens, fresh[len(steps) - 1:])
        for name, (old, new, reason) in PRESENTED_REBUILT.items():
            with self.subTest(name):
                self.assertEqual(PRESENTED.count(old), 1)
                app.write_text(PRESENTED)
                process, _ = self.start([app], "--hot")
                for step in opened:
                    self.send(process, *step)
                app.write_text(PRESENTED.replace(old, new))
                reply = self.send(process, "reload")
                self.assertEqual(reply["reload"], "restarted", [item["title"] for item in reply["items"]])
                self.assertIn(reason, reply["reason"])
                self.assertEqual(reply["items"], self.fresh_screen(app))
                self.finish(process)

    def test_edits_of_tabs_and_tool_bars(self):
        app, other = self.work / "Barred.swift", self.work / "fresh" / "Barred.swift"
        other.parent.mkdir()
        before = [["tap", "Other"], ["tap", "Counter 0"], ["tap", "Home"], ["tap", "Counter 0"]]
        for name, (old, new, expected) in BARRED_EDITS.items():
            with self.subTest(name):
                self.assertEqual(BARRED.count(old), 1)
                app.write_text(BARRED)
                process, _ = self.start([app], "--hot")
                for step in before:
                    self.send(process, *step)
                app.write_text(text := BARRED.replace(old, new))
                reply = self.send(process, "reload")
                self.assertIn(reply["reload"], ("patched", "restarted") if expected is None else (expected,), reply)
                other.write_text(text)
                if reply["reload"] == "restarted":
                    self.finish(process)
                    self.assertEqual(reply["items"], self.fresh_screen(other))
                    continue
                home = "House" if name == "name of a tab" else "Home"
                after = [["tap", "Add"], ["tap", "Other"], ["tap", home]]
                screens = [reply["items"], *(self.send(process, *step)["items"] for step in after)]
                self.finish(process)
                process, _ = self.start([other])
                title = "Clicks" if name == "child view" else "Counter"
                fresh = [self.send(process, step[0], step[1].replace("Counter", title).replace("Home", home))["items"] for step in [*before, *after]]
                self.finish(process)
                self.assertEqual(screens, fresh[len(before) - 1:])

    def test_edits_below_a_pushed_screen(self):
        app, other = self.work / "Routed.swift", self.work / "fresh" / "Routed.swift"
        other.parent.mkdir()
        for name, (old, new, kind) in ROUTED_EDITS.items():
            with self.subTest(name):
                self.assertEqual(ROUTED.count(old), 1)
                app.write_text(ROUTED)
                process, _ = self.start([app], "--hot")
                self.send(process, "tap", "Open")
                self.send(process, "tap", "Counter 0")
                app.write_text(text := ROUTED.replace(old, new))
                reply = self.send(process, "reload")
                self.finish(process)
                self.assertIn(reply["reload"], (kind,) if kind else ("patched", "restarted"), reply)
                other.write_text(text)
                process, first = self.start([other])
                if reply["reload"] == "restarted":
                    items = first["items"]
                else:
                    # The path was set before the edit.
                    self.send(process, "tap", "Open")
                    items = self.send(process, "tap", "Counter 0")["items"]
                    if name == "value of the path":
                        for item in items:
                            item["title"] = item["title"].replace("Page 3", "Page 2")
                self.finish(process)
                self.assertEqual(reply["items"], items)

    def test_edits_in_edit_mode(self):
        app, other = self.work / "Edited.swift", self.work / "fresh" / "Edited.swift"
        other.parent.mkdir()
        steps = [["tap", "Edit"], ["tap", "Row Bo"]]
        for name, (old, new, kind) in EDITED_EDITS.items():
            with self.subTest(name):
                self.assertEqual(EDITED.count(old), 1)
                app.write_text(EDITED)
                process, _ = self.start([app], "--hot")
                for step in steps:
                    before = self.send(process, *step)["items"]
                app.write_text(text := EDITED.replace(old, new))
                reply = self.send(process, "reload")
                self.finish(process)
                self.assertIn(reply["reload"], (kind,) if kind else ("patched", "restarted"), reply)
                if reply["reload"] == "patched" and name in ("selection goes away", "button goes away"):
                    # A new app has nothing to tap that leads to this screen. The mode and the selection stay.
                    left = [item["title"] for item in before if name[0] == "s" or item.get("target") != "Done"]
                    self.assertEqual([item["title"] for item in reply["items"]], left)
                    continue
                other.write_text(text)
                process, first = self.start([other])
                items = first["items"]
                if reply["reload"] != "restarted":
                    for step in steps:
                        items = self.send(process, step[0], step[1].replace("Row", "Line" if name == "row" else "Row"))["items"]
                self.finish(process)
                self.assertEqual(reply["items"], items)

    def test_edits_of_labels(self):
        self.check_edits(LABELED, LABELED_EDITS)

    def test_edits_of_toggles(self):
        self.check_edits(TOGGLED, TOGGLED_EDITS)

    def test_edits_of_gauges(self):
        self.check_edits(GAUGED, GAUGED_EDITS)

    def check_edits(self, source, edits):
        app, other = self.work / "Labeled.swift", self.work / "fresh" / "Labeled.swift"
        other.parent.mkdir()
        for name, (old, new) in edits.items():
            with self.subTest(name):
                self.assertEqual(source.count(old), 1)
                app.write_text(source)
                process, _ = self.start([app], "--hot")
                self.send(process, "tap", "Counter 0")
                app.write_text(text := source.replace(old, new))
                reply = self.send(process, "reload")
                self.finish(process)
                self.assertIn(reply["reload"], ("patched", "restarted"), reply)
                other.write_text(text)
                process, first = self.start([other])
                items = first["items"] if reply["reload"] == "restarted" else self.send(process, "tap", "Counter 0")["items"]
                self.finish(process)
                self.assertEqual(reply["items"], items)

    def test_editing_the_initial_geometry_action(self):
        source = r"""import SwiftUI
            struct Desk: View {
                @State private var width = 0
                var body: some View {
                    GeometryReader { proxy in Text("\(width) of \(Int(proxy.size.width))") }
                        .frame(width: 300)
                        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width = Int($0) }
                }
            }
            @main struct Main: App { var body: some Scene { WindowGroup { Desk() } } }
        """
        app = self.work / "Desk.swift"
        app.write_text(source)
        process, first = self.start([app], "--hot")
        self.assertEqual(first["items"][0]["title"], "300 of 300")
        app.write_text(source.replace("width = Int($0)", "width = Int($0) + 10"))
        reply = self.send(process, "reload")
        self.finish(process)
        self.assertEqual(reply["items"][0]["title"], "310 of 300")
        self.assertEqual(reply["reload"], "restarted")

    def test_return_runs_the_edited_action(self):
        text = """import SwiftUI
struct Ask: View {
    @State private var term = ""
    @State private var found = "None"
    @FocusState private var focus: Int?
    var body: some View {
        VStack {
            TextField("Term", text: $term).focused($focus, equals: 1).onSubmit { found = "Old \\(term)" }
            Text(found)
            Text("At \\(focus ?? 0)")
        }
    }
}
@main struct AskApp: App { var body: some Scene { WindowGroup { Ask() } } }
"""
        app = self.work / "Ask.swift"
        for name, old, new in (("action", '"Old ', '"New '), ("added", 'Text(found)', 'Text(found).onSubmit {}')):
            with self.subTest(name):
                app.write_text(text)
                process, _ = self.start([app], "--hot")
                self.send(process, "enter", "Term", "tea")
                app.write_text(text.replace(old, new))
                reply = self.send(process, "reload")
                self.assertIn(reply["reload"], ("patched", "restarted"), reply)
                self.send(process, "enter", "Term", "tea")
                items = json.dumps(self.send(process, "submit", "Term")["items"])
                self.finish(process)
                self.assertIn("New tea" if name == "action" else "Old tea", items)
                self.assertIn("At 0", items)

    def test_edits_of_picker_styles_and_pages(self):
        app, other = self.work / "Paged.swift", self.work / "fresh" / "Paged.swift"
        other.parent.mkdir()
        before = [["tap", "Counter 0"], ["swipe", "Counter 1", "left"], ["swipe", "Second", "right"]]
        for name, (old, new, expected) in PAGED_EDITS.items():
            with self.subTest(name):
                self.assertEqual(PAGED.count(old), 1)
                app.write_text(PAGED)
                process, _ = self.start([app], "--hot")
                for step in before:
                    self.send(process, *step)
                app.write_text(text := PAGED.replace(old, new))
                reply = self.send(process, "reload")
                self.assertIn(reply["reload"], ("patched", "restarted") if expected is None else (expected,), reply)
                other.write_text(text)
                if reply["reload"] == "restarted":
                    self.finish(process)
                    self.assertEqual(reply["items"], self.fresh_screen(other))
                    continue
                after = [["tap", "Counter 1"], *([["swipe", "Counter 2", "left"]] if ".page" in text else [])]
                screens = [reply["items"], *(self.send(process, *step)["items"] for step in after)]
                self.finish(process)
                process, _ = self.start([other])
                fresh = [self.send(process, *step)["items"] for step in [*before, *after]]
                self.finish(process)
                self.assertEqual(screens, fresh[len(before) - 1:])

    def test_unsafe_edits_rebuild_with_a_reason(self):
        for name, (old, new, reason) in REBUILT.items():
            with self.subTest(name):
                process, _ = self.start(self.write(), "--hot")
                self.send(process, "tap", "Add")
                self.write([("Shop.swift", old, new)])
                reply = self.send(process, "reload")
                if reason is None:
                    self.assertEqual((reply["ok"], reply["reload"], reply["step"]), (False, "failed", 1))
                    self.assertIn("Shop.swift", reply["error"])
                    self.assertNotIn("vphone-swift-hot", reply["error"])
                    self.assertEqual(self.send(process, "tap", "Add")["reload"], "needed")
                    self.write()
                    self.assertEqual(self.send(process, "reload")["reload"], "unchanged")
                    self.assertEqual(self.send(process, "tap", "Add")["step"], 2)
                    self.write(PATCHED["private property"])
                    self.assertEqual(self.send(process, "reload")["reload"], "patched")
                else:
                    self.assertEqual((reply["ok"], reply["reload"], reply["step"]), (True, "restarted", 0), reply)
                    self.assertIn(reason, reply["reason"])
                    self.assertEqual(reply["items"], self.fresh([("Shop.swift", old, new)], [])[0])
                self.finish(process)

    def test_checks_of_a_patched_recording_use_a_fresh_build(self):
        record = self.work / "checks.json"
        process, _ = self.start(self.write(), "--hot", "--record", record, "--verify", self.work / "passed")
        self.send(process, "tap", "Add")
        self.write(PATCHED["private property"])
        self.assertEqual(self.send(process, "reload")["reload"], "patched")
        self.assertTrue(self.send(process, "expect", "Total 40")["ok"])
        self.assertTrue(self.finish(process)[-1]["ok"])
        self.assertEqual(json.loads(record.read_text()), {"Recording": [["tap", "Add"], ["expect", "Total 40"]]})

        # The old action already added 1. A fresh build of the saved source adds 5, so its check must fail.
        process, _ = self.start(self.write(), "--hot", "--record", self.work / "old.json", "--verify", self.work / "failed")
        self.send(process, "tap", "Add")
        self.write(PATCHED["button action"])
        self.assertEqual(self.send(process, "reload")["reload"], "patched")
        self.assertTrue(self.send(process, "expect", "Total 8")["ok"])
        reply = self.finish(process, 1)[-1]
        self.assertFalse(reply["ok"])
        self.assertIn("Total 16", reply["error"])

    def test_apps_without_the_option_are_built_as_before(self):
        process, _ = self.start(self.write())
        self.finish(process)
        cache = Path(self.env["XDG_CACHE_HOME"]) / "vphone-swift-host"
        plain = [app for app in cache.glob("*/app") if not (app.parent / "hot.json").exists()]
        self.assertTrue(plain)
        for app in plain:
            self.assertFalse((app.parent / "app.swiftmodule").exists())
            self.assertFalse(b'["reload",' in app.read_bytes())
        # A normal app holds only the host files that it uses. This one draws no gradient.
        self.assertFalse(all(b"AngularGradient" in app.read_bytes() for app in plain))

    def test_apps_share_swift_and_the_host(self):
        process, _ = self.start(self.write(), "--hot")
        self.finish(process)
        made = [path.parent for path in Path(self.env["XDG_CACHE_HOME"], "vphone-swift-host").glob("*/hot.json")]
        self.assertTrue(made)
        for folder in made:
            self.assertIn(b"libvphone.so", (folder / "app").read_bytes())
            self.assertLess((folder / "app").stat().st_size, 1_000_000)

    def test_saved_answers_reach_an_app_that_shares_the_library(self):
        ferries = ROOT / "swift-host/examples/Ferries"
        process, _ = self.start([ferries / "Ferries.swift"], "--hot", "--responses", ferries / "responses.json")
        self.assertIn("2 sailings", json.dumps(self.send(process, "tap", "North")))
        self.finish(process)

    def test_nothing_is_left_behind(self):
        process, _ = self.start(self.write(), "--hot")
        children = Path(f"/proc/{process.pid}/task/{process.pid}/children").read_text().split()
        self.assertGreaterEqual(len(children), 3)
        self.finish(process)
        for child in children:
            self.assertFalse(Path("/proc", child).exists())
        self.assertFalse(list(Path(self.env["XDG_CACHE_HOME"], "vphone-swift-hot/sources").iterdir()))


if __name__ == "__main__":
    unittest.main()
