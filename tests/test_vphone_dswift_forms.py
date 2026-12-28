"""Drive form controls through real Swift bindings, then check the captured screens."""

import json
import os
import shutil
import subprocess
import tempfile
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


@unittest.skipUnless(shutil.which("swiftc"), "needs Swift on PATH")
class SwiftForms(unittest.TestCase):
    def run_form(self, source, steps, *, failure=None, locale="en_US.UTF-8"):
        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)
            (work / "Root.swift").write_text("import SwiftUI\n" + source)
            (work / "checks.json").write_text(json.dumps({"edit": steps}))
            proc = subprocess.run(
                [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "checks.json",
                 "--output", "out", "--jobs", "1"],
                cwd=work, env=dict(os.environ, LC_ALL=locale, LANG="", TZ="UTC"), capture_output=True, text=True, timeout=60,
            )
            self.assertEqual(proc.returncode, 1 if failure else 0, proc.stdout + proc.stderr)
            run = work / "out/swift-host/0001"
            trace = json.loads((run / "trace.json").read_text())
            if failure:
                self.assertIn(failure, trace["failure"])
                self.assertEqual(trace["completed"], 0)
                return
            self.assertEqual(trace["completed"], len(steps))
            frames = trace["frames"]
            self.assertEqual([f["step"] for f in frames], [
                0, *[i for i, step in enumerate(steps, 1) if step[0] in ("tap", "enter", "submit", "pump")],
            ])
            for frame in frames:
                svg = ET.parse(run / f"{frame['step']:03}.svg")
                frame["paint"] = ["".join(e.itertext()) for e in svg.findall(".//{*}text")]
            return frames

    def test_grouped_rows_keep_child_bindings(self):
        frames = self.run_form(r"""
struct Line: View {
    @Binding var count: Int
    @State private var local = 0
    var body: some View {
        Button("Stamp") { count += 1; local += 1 }
        Text("This line: \(local)")
    }
}
struct Root: View {
    @State private var stamps = 0
    var body: some View {
        Form {
            Section { Line(count: $stamps) }
            Section("Production") { Text("Stamps: \(stamps)") }
        }
    }
}
""", [["tap", "Stamp"], ["tap", "Stamp"], ["expect", "This line: 2"], ["expect", "Stamps: 2"]])
        self.assertEqual(frames[-1]["paint"], ["Stamp", "This line: 2", "Production", "Stamps: 2"])
        form, = frames[-1]["tree"]
        self.assertEqual([n["kind"] for n in form["children"]], ["column", "column"])

    def test_currency_uses_complete_localized_numbers(self):
        frames = self.run_form(r"""
struct Root: View {
    @State private var cost = 0.0
    var body: some View {
        TextField("Cost", value: $cost, format: .currency(code: "EUR"))
        Text(cost * 2, format: .currency(code: "EUR"))
        Text(40, format: .percent)
        Text(cost, format: .currency(code: "USD").locale(Locale(identifier: "en_US")))
    }
}
""", [
            ["enter", "Cost", "1.204,75"], ["expect", "2.409,50\u00a0€"], ["expect", "$1,204.75"],
            ["enter", "Cost", "4,3xyz"], ["enter", "Cost", "2,2,2"], ["enter", "Cost", "NaN"],
            ["value", "Cost", "1.204,75\u00a0€"], ["enter", "Cost", "6,25\u00a0€"], ["expect", "$6.25"],
        ], locale="de_DE.UTF-8")
        for frame in frames[1:-1]:
            self.assertEqual(frame["paint"], ["1.204,75\u00a0€", "2.409,50\u00a0€", "40\u00a0%", "$1,204.75"])

    def test_formatter_fields(self):
        self.run_form(r"""
struct Root: View {
    @State private var cost = 1204.5
    @State private var count = 3
    @State private var maybe: Double? = nil
    @State private var edits = 0
    private let decimal: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.numberStyle = .decimal
        return formatter
    }()
    var body: some View {
        TextField("Cost", value: $cost, formatter: decimal)
        TextField("Count", value: $count, formatter: decimal, onEditingChanged: { if $0 { edits += 1 } })
        TextField("Maybe", value: $maybe, formatter: decimal, onCommit: { edits += 100 })
        Text(verbatim: "\(cost) \(count) \(maybe ?? -1) \(edits)")
    }
}
""", [
            ["value", "Cost", "1,204.5"], ["value", "Maybe", ""], ["enter", "Cost", "2,000.25"], ["value", "Cost", "2,000.25"],
            ["enter", "Cost", "many"], ["value", "Cost", "2,000.25"], ["enter", "Count", "7"], ["enter", "Maybe", "0.5"],
            ["expect", "2000.25 7 0.5 1"], ["submit", "Maybe"], ["expect", "2000.25 7 0.5 101"], ["submit", "Cost"],
        ])

    def test_format_fields(self):
        self.run_form(r"""
struct Root: View {
    @State private var cost = 12.5
    @State private var count = 3
    @State private var share = 0.25
    @State private var price = Decimal(string: "9.9")!
    @State private var maybe: Double? = 2
    @State private var changes = 0
    private let name = "Count"
    private let us = Locale(identifier: "en_US")
    var body: some View {
        VStack {
            TextField("Cost", value: $cost, format: .number.precision(.fractionLength(2)).locale(us))
            TextField(name, value: $count, format: .number)
            TextField("Share", value: $share, format: .percent.locale(us))
            TextField("Price", value: $price, format: .currency(code: "USD").locale(us))
            TextField("Maybe", value: $maybe, format: .number.locale(us), prompt: Text("Any"))
            TextField(value: $count, format: .number) { Text("Labeled") }
            Text(verbatim: "\(cost) \(count) \(share) \(price) \(maybe ?? -1) \(changes)")
        }.onChange(of: cost) { changes += 1 }
    }
}
""", [
            ["value", "Cost", "12.50"], ["value", "Count", "3"], ["value", "Share", "25%"], ["value", "Price", "$9.90"], ["value", "Any", "2"],
            ["enter", "Cost", "1,234.5"], ["value", "Cost", "1,234.50"], ["enter", "Cost", "abc"], ["enter", "Cost", ""],
            ["value", "Cost", "1,234.50"], ["enter", "Cost", "80abc"], ["value", "Cost", "80.00"], ["expect", "80.0 3 0.25 9.9 2.0 2"],
            ["enter", "Count", "7"], ["value", "Labeled", "7"], ["enter", "Share", "40%"], ["enter", "Price", "$1,000.25"],
            ["expect", "80.0 7 0.4 1000.25 2.0 2"], ["enter", "Price", "5"], ["enter", "Any", "abc"], ["value", "Any", "2"],
            ["enter", "Any", ""], ["expect", "80.0 7 0.4 5 -1.0 2"], ["enter", "Any", "1.5"], ["expect", "80.0 7 0.4 5 1.5 2"],
        ])

    def test_field_actions(self):
        self.run_form(r"""
struct Root: View {
    @State private var name = ""
    @State private var log = ""
    var body: some View {
        TextField("Both", text: $name, onEditingChanged: { log += $0 ? "(" : ")" }, onCommit: { log += "!" })
        TextField("Editing", text: $name, onEditingChanged: { log += $0 ? "<" : ">" })
        TextField("Commit", text: $name, onCommit: { log += "!" })
        TextField("Trailing", text: $name) { log += "!" }
        Text(verbatim: "Name \(name) \(log)")
    }
}
""", [["enter", "Both", "a"], ["expect", "Name a ()"], ["enter", "Editing", "b"], ["enter", "Commit", "c"],
              ["enter", "Trailing", "d"], ["expect", "Name d ()<>"],
              ["submit", "Both"], ["submit", "Editing"], ["submit", "Commit"], ["submit", "Trailing"], ["expect", "Name d ()<>!!!"]])

    def test_dates(self):
        self.run_form(r"""
struct Root: View {
    private let stamp = Date(timeIntervalSince1970: 1_790_000_000)
    private let now = Date()
    var body: some View {
        VStack {
            Text(stamp, style: .date)
            Text(stamp, style: .time).font(.caption)
            Text(now - 8_585, style: .relative)
            Text(now - 100_000, style: .offset)
            Text(now - 100_005, style: .timer)
            Text(now - 65, style: .timer)
        }
    }
}
""", [["expect", "September 21, 2026"], ["expect", "2:13\u202fPM"], ["expect", "2 hr, 23 min"], ["expect", "+1 day"],
              ["expect", "27:46:45"], ["expect", "1:05"]])

    def test_texts_that_count(self):
        self.run_form(r"""
struct Root: View {
    @State private var start: Date?
    var body: some View {
        VStack {
            Button("Start") { start = Date() }
            if let start {
                Text(start - 45.5, style: .relative)
                Text(start - 45.5, style: .offset)
                Text(start + 8_583.5, style: .relative)
                Text(start + 8_583.5, style: .timer)
                Text(start - 40_000_000, style: .relative)
            }
        }
    }
}
""", [["tap", "Start"], ["expect", "45 sec"], ["expect", "+45 seconds"], ["expect", "2 hr, 23 min"], ["expect", "2:23:03"],
              ["expect", "1 yr, 3 mths"],
              ["pump", "3000"], ["expect", "48 sec"], ["expect", "+48 seconds"], ["expect", "2:23:00"],
              ["pump", "3000"], ["expect", "51 sec"], ["expect", "2 hr, 22 min"]])

    def test_timers_read_as_recorded(self):
        """TimerTexts in swiftui-reference: what each text reads 0.5 and 3.5 seconds after it appears."""
        rows = [
            ("Text(timerInterval: from...to)", "1:06:40", "1:06:37"),
            ("Text(timerInterval: from...to, countsDown: false)", "0:10", "0:13"),
            ("Text(timerInterval: from...to, showsHours: false)", "66:40", "66:37"),
            ("Text(timerInterval: (start - 7_500)...to, countsDown: false, showsHours: false)", "125:00", "125:03"),
            ("Text(timerInterval: from...to, pauseTime: start - 4)", "1:06:40", "1:06:37"),
            ("Text(timerInterval: from...to, pauseTime: start - 4, countsDown: false)", "0:06", "0:06"),
            ("Text(timerInterval: (start - 60)...(start - 20))", "0:00", "0:00"),
            ("Text(timerInterval: (start - 60)...(start - 20), countsDown: false)", "0:40", "0:40"),
            ("Text(timerInterval: (start + 20)...(start + 60))", "0:40", "0:40"),
            ("Text(timerInterval: (start + 20)...(start + 60), countsDown: false)", "0:00", "0:00"),
            ("Text(timerInterval: from...(start + 2))", "0:02", "0:00"),
            ("Text(start - 10 * 86_400, style: .relative)", "10 days", "10 days"),
            ("Text(start - 800 * 86_400, style: .relative)", "2 yrs, 2 mths", "2 yrs, 2 mths"),
            ("Text(start - 2 * 86_400 - 60, style: .relative)", "2 days", "2 days"),
            ("Text(start - 125, style: .relative)", "2 min, 5 sec", "2 min, 8 sec"),
            ("Text(start + 2, style: .relative)", "1 sec", "1 sec"),
            ("Text(start + 2, style: .offset)", "\u22121 second", "+1 second"),
            ("Text(start - 10 * 86_400, style: .offset)", "+10 days", "+10 days"),
            ("Text(start + 2, style: .timer)", "0:01", "0:01"),
        ]
        views = "\n".join(row[0] for row in rows)
        source = f"""
struct Root: View {{
    @State private var start: Date?
    var body: some View {{
        VStack {{
            Button("Start") {{ start = Date() - 0.5 }}
            if let start {{ clocks(start, start - 10, start + 4_000) }}
        }}
    }}
    @ViewBuilder func clocks(_ start: Date, _ from: Date, _ to: Date) -> some View {{
        ScrollView {{ VStack {{ {views} }} }}
    }}
}}
"""
        def texts(nodes):
            for node in nodes:
                if node["kind"] == "text":
                    yield node["title"]
                yield from texts(node.get("children") or [])

        frames = self.run_form(source, [["tap", "Start"], ["expect", "10 days"], ["pump", "3000"]])
        for frame, column in ((frames[1], 1), (frames[2], 2)):
            shown = list(texts(frame["tree"]))
            self.assertEqual(shown, [row[column] for row in rows])

    def test_toggle_styles(self):
        frames = self.run_form(r"""
struct Checkbox: ToggleStyle {
    @State private var taps = 0
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            Button(configuration.isOn ? "Untick" : "Tick") { configuration.isOn.toggle(); taps += 1 }
            configuration.label
            Text(verbatim: "taps \(taps)")
        }
    }
}
struct Root: View {
    @State private var first = false
    @State private var second = true
    @State private var third = false
    var body: some View {
        VStack {
            Toggle("First", isOn: $first).toggleStyle(Checkbox())
            VStack { Toggle("Second", isOn: $second).toggleStyle(SwitchToggleStyle(tint: .orange)) }.toggleStyle(Checkbox())
            Toggle("Third", isOn: $third).toggleStyle(.button)
            Toggle("Fourth", isOn: $third).toggleStyle(.switch)
            Text(verbatim: "\(first) \(second) \(third)")
        }
    }
}
""", [["expect", "First"], ["tap", "Tick"], ["expect", "taps 1"], ["expect", "true true false"], ["tap", "Untick"], ["expect", "taps 2"],
              ["tap", "Second"], ["value", "Second", "off"], ["value", "Third", "off"], ["tap", "Third"], ["value", "Third", "on"],
              ["value", "Fourth", "on"], ["expect", "false false true"]])
        self.assertIn('"tint": "orange"', json.dumps(frames[0]["tree"]))

    def test_field_styles_of_an_app(self):
        frames = self.run_form(r"""
struct Boxed: TextFieldStyle {
    let tint: Color
    @State private var edits = 0
    func _body(configuration: TextField<Self._Label>) -> some View {
        HStack {
            Image(systemName: "magnifyingglass")
            configuration.textFieldStyle(.plain)
            Button("Count") { edits += 1 }
            Text(verbatim: "count \(edits)")
        }.padding(10).background(tint, in: .capsule)
    }
}
struct Padded: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View { configuration.padding(16).background(Color.yellow) }
}
extension TextFieldStyle where Self == Boxed {
    static func boxed(_ tint: Color) -> Self { Boxed(tint: tint) }
}
struct Root: View {
    @State private var first = ""
    @State private var second = ""
    @State private var third = 0
    @FocusState private var focus: Int?
    var body: some View {
        VStack {
            TextField("First", text: $first).textFieldStyle(.boxed(.green)).focused($focus, equals: 1)
            VStack {
                TextField("Second", text: $second).textFieldStyle(RoundedBorderTextFieldStyle())
                TextField("Third", value: $third, format: .number).focused($focus, equals: 3)
            }.textFieldStyle(Padded())
            Text(verbatim: "\(first) \(second) \(third) \(focus ?? 0)")
        }.onSubmit { first = "sent" }.defaultFocus($focus, 3)
            .onKeyPress(.return) { .handled }.onKeyPress(keys: [.upArrow, "a"]) { $0.key == "a" ? .handled : .ignored }
            .accessibilityActions { Button("Later") {} }
    }
}
""", [["expect", "  0 3"], ["enter", "First", "a"], ["expect", "a  0 1"], ["tap", "Count"], ["expect", "count 1"], ["enter", "Second", "b"],
              ["enter", "Third", "7"], ["expect", "a b 7 3"], ["submit", "First"], ["expect", "sent b 7 0"], ["expect", "count 1"]])
        tree = json.dumps(frames[0]["tree"])
        self.assertEqual(tree.count('"green"'), 1)
        self.assertEqual(tree.count('"yellow"'), 1)
        self.assertEqual(tree.count('"textFieldStyle": "roundedBorder"'), 1)

    def test_the_scene_becomes_active_after_the_first_screen(self):
        """As recorded in LaunchPhase."""
        self.run_form(r"""
struct Root: View {
    @Environment(\.scenePhase) private var phase
    @State private var log: [String] = []
    var body: some View {
        Text(log.joined(separator: " "))
            .onAppear { log.append("appear \(phase)") }
            .onChange(of: phase, initial: true) { old, new in log.append("\(old)>\(new)") }
        Button("Next") { log.append("tap \(phase)") }
    }
}
""", [["expect", "appear inactive inactive>inactive inactive>active"], ["tap", "Next"],
      ["expect", "appear inactive inactive>inactive inactive>active tap active"]])

    def test_a_value_is_not_drawn_as_a_symbol(self):
        frames = self.run_form(r"""
struct Root: View {
    @State private var on = true
    var body: some View {
        VStack {
            Button("Rate") {}.accessibilityValue("3 of 5")
            Button("Star", systemImage: "star") {}.accessibilityValue("4 of 5")
            Toggle("Bold", systemImage: "bold", isOn: $on).toggleStyle(.button)
        }
    }
}
""", [["value", "Rate", "3 of 5"], ["value", "Star", "4 of 5"], ["value", "Bold", "on"], ["tap", "Bold"], ["value", "Bold", "off"]])
        rate, star, bold = [button["content"] for button in frames[0]["tree"][0]["children"]]
        self.assertEqual([view["title"] for view in rate], ["Rate"])
        for content, names in ((star, ["star", "Star"]), (bold, ["bold", "Bold"])):
            self.assertEqual([view["title"] for view in content[0]["children"]], names)

    def test_accessibility_values(self):
        self.run_form(r"""
struct Root: View {
    @State private var on = true
    var body: some View {
        Text("Rating").accessibilityValue("3 of 5").accessibilityAddTraits([.isHeader, .isButton]).accessibilityRemoveTraits(.isImage)
        Circle().accessibilityLabel("Dot").accessibilityValue(Text(verbatim: "red")).accessibilityAction(named: "Paint") { on = false }
        Button("Save") {}.accessibility(value: Text("later")).accessibility(identifier: "save").accessibilityAction { on = false }
        Toggle("On", isOn: $on).accessibilityValue("maybe")
        Text("Hidden").accessibilityHidden(true)
        Text("Old").accessibility(hidden: true).accessibility(label: Text("Older"))
    }
}
""", [["value", "Rating", "3 of 5"], ["value", "Dot", "red"], ["value", "save", "later"], ["value", "On", "on"], ["expect", "Hidden"],
              ["expect", "Older"], ["tap", "Save"], ["value", "On", "on"]])

    def test_modifiers_without_effect_on_a_check(self):
        self.run_form(r"""
struct Root: View {
    @State private var count = 0
    var body: some View {
        VStack {
            Button("Add") { count += 1 }.textContentType(.emailAddress)
                .sensoryFeedback(.success, trigger: count)
                .sensoryFeedback(.impact(weight: .light), trigger: count) { old, new in new > old }
                .sensoryFeedback(trigger: count) { _, new in new > 3 ? .increase : nil }
            Text(verbatim: "Count \(count)").help("How often").drawingGroup().drawingGroup(opaque: true, colorMode: .linear)
        }
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 4, style: .continuous))
        .contentShape([.interaction, .accessibility], .buttonBorder).contentShape(.buttonBorder)
        .presentationSizing(.page).presentationSizing(.fitted.sticky(horizontal: true))
        .menuOrder(.fixed).privacySensitive()
        .persistentSystemOverlays(.hidden)
    }
}
""", [["tap", "Add"], ["expect", "Count 1"], ["did", "haptic", "notification success"], ["did", "haptic", "impact light"]])

    def test_device_region(self):
        source = """
@MainActor let money: NumberFormatter = {
    let formatter = NumberFormatter()
    formatter.numberStyle = .currency
    return formatter
}()
struct Root: View {
    private let day = Date(timeIntervalSince1970: 1_790_000_000)
    @State private var price = 5.0
    var body: some View {
        VStack {
            Text(verbatim: "\\(Locale.current.identifier) \\(Locale.autoupdatingCurrent.identifier) \\(Calendar.current.firstWeekday)")
            Text(verbatim: money.string(from: 1234.5) ?? "none")
            Text(verbatim: "\\(day.formatted(date: .numeric, time: .omitted)), \\(12.5.formatted(.currency(code: "USD")))")
            Text(verbatim: 12.5.formatted(.currency(code: "EUR").locale(Locale(identifier: "de_DE"))))
            TextField("Price", value: $price, formatter: money)
        }
    }
}
"""
        for locale in ("", "C.UTF-8"):
            self.run_form(source, [["expect", "en_US en_US 1"], ["expect", "$1,234.50"], ["expect", "9/21/2026, $12.50"], ["expect", "12,50\u00a0€"],
                                   ["value", "Price", "$5.00"]], locale=locale)
        self.run_form(source, [["expect", "de_DE de_DE 2"], ["expect", "1.234,50\u00a0€"], ["expect", "21.9.2026, 12,50\u00a0$"],
                               ["value", "Price", "5,00\u00a0€"]], locale="de_DE.UTF-8")

    def test_relative_dates(self):
        self.run_form(r"""
@MainActor let words: RelativeDateTimeFormatter = {
    let formatter = RelativeDateTimeFormatter()
    formatter.locale = Locale(identifier: "en_US")
    return formatter
}()
struct Root: View {
    private func text(_ seconds: Double, _ units: RelativeDateTimeFormatter.UnitsStyle = .full, named: Bool = false) -> Text {
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        (words.unitsStyle, words.dateTimeStyle) = (units, named ? .named : .numeric)
        return Text(verbatim: words.localizedString(for: now.addingTimeInterval(seconds), relativeTo: now))
    }
    var body: some View {
        text(-6_600)
        text(6_600, .short)
        text(-86_400, named: true)
        text(-1_814_400, .abbreviated)
        text(0)
        text(-300, .spellOut)
        Text(verbatim: words.localizedString(from: DateComponents(day: 3)))
    }
}
""", [["expect", words] for words in ("1 hour ago", "in 1 hr.", "yesterday", "3w ago", "in 0 seconds", "five minutes ago", "in three days")])

    def test_durations(self):
        """The words come from ICU, as on Apple. Which units stay is by Apple's documentation, not yet by a recording."""
        cases = [
            ("5", "5"), ("65", "1:05"), ("3605", "1:00:05"), ("0", "0"), ("-3665", "-1:01:05"),
            ("65, zeros: .pad", "00:01:05"), ("65, zeros: []", "0:01:05"),
            ("34890, .abbreviated", "9h 41m 30s"), ("34890, .short", "9 hr, 41 min, 30 sec"), ("34890, .brief", "9hr 41min 30sec"),
            ("34890, .full", "9 hours, 41 minutes, 30 seconds"), ("34890, .spellOut", "nine hours, forty-one minutes, thirty seconds"),
            ("3605, .full", "1 hour, 5 seconds"), ("3605, .full, zeros: .pad", "1 hour, 0 minutes, 5 seconds"), ("0, .full", "0 seconds"),
            ("34890, .full, most: 1", "10 hours"), ("34890, most: 2", "9:42"),
            ("40_000_000", "11,111:06:40"), ("3605, most: 1", "1:00"), ("600, most: 1", "10:00"), ("3605, zeros: .dropAll", "1h 5s"),
            ("600, .full, zeros: .dropMiddle", "10 minutes, 0 seconds"), ("-65, zeros: .pad", "00:01:05"), ("-3665, zeros: .pad", "-01:01:05"), ("34890, .full, language: \"fr_FR\"", "9\u00a0heures, 41 minutes et 30\u00a0secondes"),
        ]
        shown = "\n".join(f"Text(verbatim: words({call}))" for call, _ in cases)
        self.run_form(r"""
@MainActor func words(
    _ seconds: Double, _ style: DateComponentsFormatter.UnitsStyle = .positional,
    zeros: DateComponentsFormatter.ZeroFormattingBehavior = .default, most: Int = 0, language: String = "en_US"
) -> String {
    let formatter = DateComponentsFormatter()
    (formatter.allowedUnits, formatter.unitsStyle) = ([.hour, .minute, .second], style)
    (formatter.zeroFormattingBehavior, formatter.maximumUnitCount) = (zeros, most)
    formatter.calendar?.locale = Locale(identifier: language)
    return formatter.string(from: seconds) ?? "none"
}
struct Root: View {
    private var between: String {
        let formatter = DateComponentsFormatter()
        (formatter.allowedUnits, formatter.unitsStyle) = ([.day, .month, .year], .full)
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        return formatter.string(from: start, to: Calendar.current.date(byAdding: DateComponents(month: 14, day: 2), to: start)!) ?? "none"
    }
    var body: some View {
        ScrollView {
            Group { SHOWN }
            Text(verbatim: between)
            Text(verbatim: DateComponentsFormatter.localizedString(from: DateComponents(minute: 90), unitsStyle: .full)!)
        }
    }
}
""".replace("SHOWN", shown), [["expect", words] for words in [*(w for _, w in cases), "1 year, 2 months, 2 days", "1 hour, 30 minutes"]])

    def test_drafts_follow_focus_not_the_model(self):
        frames = self.run_form(r"""
struct Root: View {
    @State private var rent = 2.5
    @State private var fee = 1.0
    @FocusState private var editingRent: Bool
    @FocusState private var editingFee: Bool
    var body: some View {
        NavigationStack {
            VStack {
                TextField("Rent", value: $rent, format: .currency(code: "USD"))
                    .keyboardType(.decimalPad).focused($editingRent)
                TextField("Fee", value: $fee, format: .currency(code: "USD")).focused($editingFee)
                Text(rent + fee, format: .currency(code: "USD"))
                Button("Waive") { fee = 0 }
            }.toolbar {
                if editingRent { Button("Set rent") { editingRent = false } }
                if editingFee { Button("Set fee") { editingFee = false } }
            }
        }
    }
}
""", [
            ["absent", "Set rent"], ["tap", "Rent"], ["expect", "Set rent"], ["enter", "Rent", "32.1"],
            ["expect", "$33.10"], ["enter", "Rent", "9.x"], ["value", "Rent", "9.x"],
            ["expect", "$33.10"], ["enter", "Fee", "3"], ["absent", "Set rent"], ["expect", "Set fee"],
            ["value", "Rent", "$32.10"], ["expect", "$35.10"], ["tap", "Waive"], ["value", "Fee", "$0.00"],
            ["enter", "Fee", ""], ["tap", "Set fee"], ["absent", "Set fee"], ["value", "Fee", "$0.00"],
            ["expect", "$32.10"],
        ])
        self.assertIn("9.x", frames[3]["paint"])
        self.assertIn("$33.10", frames[3]["paint"])
        self.assertNotIn("9.x", frames[4]["paint"])

    def test_leaving_the_field_ends_editing(self):
        self.run_form(r"""
struct Root: View {
    @State private var cost = 4.0
    @State private var plan = 1
    @State private var locked = false
    @FocusState private var editing: Bool
    var body: some View {
        NavigationStack {
            Form {
                if !locked {
                    TextField("Cost", value: $cost, format: .currency(code: "USD")).focused($editing)
                }
                Toggle("Lock", isOn: $locked)
                Picker("Plan", selection: $plan) { ForEach(1..<4) { Text("Plan \($0)") } }
                    .pickerStyle(.navigationLink)
            }.toolbar { if editing { Button("Done") { editing = false } } }
        }
    }
}
""", [
            ["enter", "Cost", "7.x"], ["expect", "Done"], ["tap", "Plan"], ["tap", "Plan 3"],
            ["absent", "Done"], ["value", "Cost", "$4.00"], ["enter", "Cost", "6"], ["expect", "Done"],
            ["tap", "Lock"], ["absent", "Done"], ["tap", "Lock"], ["absent", "Done"], ["value", "Cost", "$6.00"],
        ])

    def test_one_focus_state_names_several_fields(self):
        self.run_form(r"""
enum Entry: Hashable { case name, note, extra }
struct NoteField: View {
    @Binding var note: String
    @FocusState.Binding var focus: Entry?
    var body: some View {
        TextField("Note", text: $note).focused($focus, equals: .note)
        if focus == .note { Text("Writing a note") }
        Button("To name") { focus = .name }
    }
}
struct NumberField: View {
    @Binding var text: String
    let focus: FocusState<Int?>.Binding
    let number: Int
    var body: some View { TextField("Number \(number)", text: $text).focused(focus, equals: number) }
}
struct Root: View {
    @State private var name = ""
    @State private var note = ""
    @State private var extra = ""
    @State private var numbers = ["", ""]
    @State private var hasExtra = false
    @State private var moves = 0
    @FocusState private var focus: Entry?
    @FocusState private var number: Int?
    var body: some View {
        VStack {
            TextField("Name", text: $name).focused($focus, equals: .name)
            NoteField(note: $note, focus: $focus)
            if hasExtra { TextField("Extra", text: $extra).focused($focus, equals: .extra) }
            ForEach(0..<2) { NumberField(text: $numbers[$0], focus: $number, number: $0) }
            Text("In \(focus.map { "\($0)" } ?? "none"), \(number ?? -1), moved \(moves)")
            Button("Next") { focus = focus == .name ? .note : .name }
            Button("Add") { hasExtra = true; focus = .extra }
            Button("Remove") { hasExtra = false }
            Button("Second number") { number = 1 }
            Button("Done") { focus = nil }
        }.onChange(of: focus) { moves += 1 }
    }
}
""", [
            ["expect", "In none, -1, moved 0"], ["tap", "Name"], ["expect", "In name, -1, moved 1"],
            ["enter", "Note", "a"], ["expect", "In note, -1, moved 2"], ["expect", "Writing a note"],
            ["tap", "To name"], ["absent", "Writing a note"], ["expect", "In name, -1, moved 3"],
            ["tap", "Next"], ["expect", "In note, -1, moved 4"], ["tap", "Second number"], ["expect", "In none, 1, moved 5"],
            ["tap", "Done"], ["expect", "In none, 1, moved 5"], ["enter", "Number 0", "7"], ["expect", "In none, 0, moved 5"],
            ["tap", "Add"], ["expect", "In extra, -1, moved 6"], ["tap", "Remove"], ["expect", "In none, -1, moved 7"],
            ["tap", "Name"], ["tap", "Done"], ["expect", "In none, -1, moved 9"], ["value", "Note", "a"], ["value", "Number 0", "7"],
        ])

    def test_return_submits_the_field(self):
        self.run_form(r"""
enum Entry { case name, code }
struct Root: View {
    @State private var name = ""
    @State private var code = ""
    @State private var chat = ""
    @State private var plain = ""
    @State private var cost = 1.0
    @State private var log = ""
    @FocusState private var focus: Entry?
    @FocusState private var chatting: Bool
    @FocusState private var pricing: Bool
    var body: some View {
        VStack {
            VStack {
                TextField("Name", text: $name).focused($focus, equals: .name).submitLabel(.next)
                SecureField("Code", text: $code).focused($focus, equals: .code)
            }.onSubmit {
                log += focus == .name ? "n" : "c"
                focus = focus == .name && !name.isEmpty ? .code : nil
            }
            TextField("Chat", text: $chat).focused($chatting).onSubmit { log += "<\(chat)>"; chat = ""; chatting = true }
            TextField("Plain", text: $plain).onSubmit { log += "i" }.onSubmit(of: .search) { log += "s" }.onSubmit { log += "o" }
            TextField("Cost", value: $cost, format: .currency(code: "USD")).focused($pricing).onSubmit { log += "$" }
            TextField("Grows", text: $plain, axis: .vertical).onSubmit { log += "never" }
            TextField("Off", text: $plain).onSubmit { log += "never" }.disabled(true)
            Text("Log \(log)")
            Text("Focus \(focus.map { "\($0)" } ?? "none") \(chatting) \(pricing)")
        }
    }
}
""", [
            ["submit", "Name"], ["expect", "Log n"], ["expect", "Focus none false false"],
            ["enter", "Name", "Mara"], ["submit", "Name"], ["expect", "Log nn"], ["expect", "Focus code false false"],
            ["submit", "Code"], ["expect", "Log nnc"], ["expect", "Focus none false false"],
            ["enter", "Chat", "hi"], ["submit", "Chat"], ["expect", "Log nnc<hi>"], ["value", "Chat", ""], ["expect", "Focus none true false"],
            ["submit", "Plain"], ["expect", "Log nnc<hi>io"],
            ["enter", "Cost", "2.5"], ["value", "Cost", "2.5"], ["submit", "Cost"], ["value", "Cost", "$2.50"], ["expect", "Log nnc<hi>io$"],
            ["expect", "Focus none false false"],
        ])
        for step, reason in (["submit", "Go"], "does not support submit"), (["submit", "Notes"], "Return adds a line to Notes"):
            with self.subTest(step=step):
                self.run_form("""
struct Root: View {
    @State private var notes = ""
    var body: some View { VStack { Button("Go") {}; TextField("Notes", text: $notes, axis: .vertical) } }
}
""", [step, ["expect", "Go"]], failure=reason)

    def test_picker_ids_and_navigation(self):
        frames = self.run_form(r"""
struct Root: View {
    @State private var yards = 1
    @State private var rate = 35
    var body: some View {
        NavigationStack {
            Form {
                Picker("Yards", selection: $yards) {
                    ForEach(6..<10) { Text("\($0) yd") }
                }
                Picker("Discount", selection: $rate) {
                    ForEach([35, 10, 25], id: \.self) { Text($0, format: .percent) }
                }.pickerStyle(.segmented)
                Picker("Discount", selection: $rate) {
                    ForEach(0..<40) { Text($0, format: .percent) }
                }.pickerStyle(.navigationLink)
                Text("Quote: \((yards + 6) * (100 - rate))")
            }.navigationTitle("Fabric")
        }
    }
}
""", [
            ["value", "Yards", "7 yd"], ["absent", "9 yd"], ["tap", "Yards"], ["tap", "9 yd"],
            ["value", "Yards", "9 yd"], ["tap", "10%"], ["value", "Discount", "10%"],
            ["expect", "Quote: 810"], ["tap", "Discount"], ["absent", "Fabric"], ["tap", "Back"],
            ["expect", "Quote: 810"], ["tap", "Discount"], ["tap", "21%"], ["value", "Discount", "21%"],
            ["expect", "Quote: 711"], ["absent", "Back"], ["tap", "25%"], ["expect", "Quote: 675"],
        ])
        self.assertIn("Quote: 675", frames[-1]["paint"])
        self.assertIn("21%", frames[-3]["paint"])

    def test_picker_requires_text_options(self):
        self.run_form(r"""
struct Root: View {
    @State private var index = 1
    var body: some View {
        Picker("Size", selection: $index) {
            ForEach(1..<4) { i in Button("Set") { index = i } }
        }
    }
}
""", [["tap", "Size"], ["expect", "Set"]], failure="Picker needs one Text")
